import Foundation

/// Cliente de la API propia de Ollama (`/api/chat`), no la compatible con OpenAI: solo esta deja fijar el contexto en
/// cada petición. Sin clave; los documentos no salen del Mac salvo que `OLLAMA_HOST` apunte a otra máquina.
public struct OllamaProvider: LLMProvider {
    public let id = ProviderID.ollama
    public let model: String
    public let server: OllamaServer
    private let transport: any HTTPTransport
    private let policy: RetryPolicy

    /// Los contextos que se piden, de menor a mayor. Dentro de una ejecución el valor solo sube (`ContextFloor`): cada
    /// cambio hace que Ollama recargue el modelo, y alternar entre 16k y 32k lo recargaba decenas de veces por lote.
    static let contextSizes = [16_384, 32_768, 65_536]
    /// Lo que cuenta una imagen al estimar, por lo alto (los modelos con visión van de ~1.700 a ~3.000).
    static let tokensPerImage = 3_000
    /// Plazo por petición: la primera carga del modelo y los Macs lentos tardan minutos, no segundos.
    static let timeout: TimeInterval = 600
    /// Que el modelo siga cargado entre documentos de un lote, sin ocupar la memoria del Mac mucho más (lo de Ollama).
    static let keepAlive = "5m"

    private let capabilitiesCache = CapabilitiesCache()
    private let contextFloor = ContextFloor()

    public init(server: OllamaServer, model: String = ProviderID.ollama.defaultModel,
                transport: any HTTPTransport = URLSessionTransport(), policy: RetryPolicy = .init(maxAttempts: 2)) {
        self.server = server
        self.model = model
        // Una conexión rechazada sale como error propio y `sendWithRetry` no la reintenta: no es un corte pasajero.
        self.transport = RefusalTransport(base: transport, address: server.display)
        self.policy = policy
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        // Un modelo cloud no se ejecuta en este Mac: se rechaza antes de preguntar nada a Ollama.
        if Self.isCloudModelName(model) { throw LLMError.localModelIsCloud(model) }
        // Lo que no cabría en ningún modelo se rechaza sin preguntar nada a Ollama.
        _ = try Self.contextSize(for: request)
        let capabilities = try await capabilities()
        // Nunca menos que el mayor ya pedido en esta ejecución: Ollama recarga el modelo cada vez que cambia `num_ctx`.
        let contextSize = await contextFloor.raise(
            to: try Self.contextSize(for: request, modelLimit: capabilities.contextLength))
        var urlRequest = jsonRequest(path: "api/chat", timeout: Self.timeout)
        urlRequest.httpBody = try body(for: request, contextSize: contextSize, capabilities: capabilities).encodedData()
        let model = model
        let data = try await sendWithRetry(urlRequest, transport: transport, policy: policy) { status, data in
            Self.classify(status: status, data: data, model: model)
        }
        return try Self.parse(data)
    }

    /// Solo los modelos con visión reciben imágenes. Si Ollama no responde o falta el modelo, se preparan igual: así un
    /// escaneado sin texto llega a la primera petición, que da el error, y no queda guardado como «sin texto».
    public func acceptsImages() async -> Bool {
        do { return try await capabilities().vision } catch { return true }
    }

    /// Lo que sabe hacer el modelo, preguntado a `/api/show` hasta que responde bien (luego, una vez por proveedor). Si
    /// Ollama no responde o falta el modelo, se dice ya; cualquier otro fallo vale como «sin visión ni razonamiento»
    /// para esa petición, y la siguiente vuelve a preguntar para no quedarse sin el límite del modelo.
    func capabilities() async throws -> OllamaCapabilities {
        if let known = await capabilitiesCache.value { return known }
        var urlRequest = jsonRequest(path: "api/show", timeout: 30)
        urlRequest.httpBody = try (["model": .string(model)] as JSONValue).encodedData()
        var found = OllamaCapabilities(vision: false, thinking: false)
        do {
            let (data, response) = try await transport.send(urlRequest)
            switch Self.classify(status: response.statusCode, data: data, model: model) {
            case .success:
                let json = try? JSONDecoder().decode(JSONValue.self, from: data)
                if let json, Self.isRemote(json) { throw LLMError.localModelIsCloud(model) }
                let names = json?["capabilities"]?.arrayValue?.compactMap(\.stringValue) ?? []
                found = OllamaCapabilities(vision: names.contains("vision"), thinking: names.contains("thinking"),
                                           contextLength: Self.contextLength(json?["model_info"]))
                await capabilitiesCache.store(found)
            case .fail(.localModelMissing(let name)):
                throw LLMError.localModelMissing(name)
            default:
                break
            }
        } catch let error as LLMError {
            throw error
        } catch {
            // Sin respuesta útil: se lee sin extras.
        }
        return found
    }

    /// Los modelos cloud de Ollama llevan la etiqueta `cloud` o una que acaba en `-cloud` (`gemma4:cloud`,
    /// `gpt-oss:120b-cloud`); `cloudy:7b` no lo es.
    public static func isCloudModelName(_ name: String) -> Bool {
        guard let tag = name.lowercased().split(separator: ":", omittingEmptySubsequences: false).last,
              name.contains(":") else { return false }
        return tag == "cloud" || tag.hasSuffix("-cloud")
    }

    /// `/api/tags` y `/api/show` traen `remote_host` o `remote_model` (no vacíos) cuando el modelo lo ejecuta otro.
    static func isRemote(_ json: JSONValue) -> Bool {
        ["remote_host", "remote_model"].contains { !(json[$0]?.stringValue ?? "").isEmpty }
    }

    /// El contexto máximo del modelo: la clave `<arquitectura>.context_length` de `model_info`.
    static func contextLength(_ info: JSONValue?) -> Int? {
        guard case .object(let fields)? = info else { return nil }
        return fields.first { $0.key.hasSuffix(".context_length") }?.value.intValue
    }

    private func jsonRequest(path: String, timeout: TimeInterval) -> URLRequest {
        var urlRequest = URLRequest(url: server.baseURL.appendingPathComponent(path))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return urlRequest
    }

    /// El menor contexto en que cabe la petición con su salida, sin pasar del límite del propio modelo (Ollama lo
    /// rebajaría sin avisar). Se estima por lo alto para no clasificar nunca con el prompt recortado: si no cabe, no se
    /// envía.
    public static func contextSize(for request: LLMRequest, modelLimit: Int? = nil) throws -> Int {
        let schema = (try? request.schema.encodedData()).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let estimated = [request.system, request.cachedContext, request.userText, schema].map(estimatedTokens).reduce(0, +)
            + tokensPerImage * request.images.count
        let needed = estimated + request.maxOutputTokens
        var sizes = contextSizes
        if let modelLimit, modelLimit > 0, modelLimit < contextSizes.last! {
            sizes = contextSizes.filter { $0 < modelLimit } + [modelLimit]
        }
        guard let size = sizes.first(where: { $0 >= needed }) else {
            throw LLMError.contextTooSmall(needed: needed, limit: sizes.last!)
        }
        return size
    }

    /// Cada cifra y cada signo ASCII cuentan como un token (los tokenizadores los separan: un extracto bancario es casi
    /// todo cifras); el resto, un token cada 3 bytes.
    static func estimatedTokens(_ text: String) -> Int {
        var whole = 0, rest = 0
        for byte in text.utf8 {
            if (0x30...0x39).contains(byte) || (0x21...0x2F).contains(byte) || (0x3A...0x40).contains(byte)
                || (0x5B...0x60).contains(byte) || (0x7B...0x7E).contains(byte) {
                whole += 1
            } else {
                rest += 1
            }
        }
        return whole + (rest + 2) / 3
    }

    /// Las imágenes solo van a modelos que las ven; sin ellas queda el texto del OCR. El razonamiento se apaga en los
    /// modelos que lo tienen: gastaría contexto y tiempo.
    func body(for request: LLMRequest, contextSize: Int, capabilities: OllamaCapabilities) -> JSONValue {
        var user: [String: JSONValue] = ["role": "user", "content": .string(request.userText)]
        if capabilities.vision, !request.images.isEmpty {
            user["images"] = .array(request.images.map { .string($0.data.base64EncodedString()) })
        }
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": [
                ["role": "system", "content": .string(request.system + "\n\n" + request.cachedContext)],
                .object(user),
            ],
            "format": request.schema,
            "stream": false,
            "keep_alive": .string(Self.keepAlive),
            "options": ["num_ctx": .int(contextSize), "temperature": 0, "num_predict": .int(request.maxOutputTokens)],
        ]
        if capabilities.thinking { body["think"] = false }
        return .object(body)
    }

    /// 404 con «not found» en el error de Ollama es que falta el modelo; un 404 de otra cosa (por ejemplo, otro
    /// servidor en esa dirección) es un rechazo. Los 5xx (memoria, carga) se reintentan una vez.
    public static func classify(status: Int, data: Data, model: String) -> RetryDecision {
        let ollamaError = (try? JSONDecoder().decode(JSONValue.self, from: data))?["error"]?.stringValue
        switch status {
        case 200..<300: return .success
        case 404 where ollamaError?.localizedCaseInsensitiveContains("not found") == true:
            return .fail(.localModelMissing(model))
        case 500...599: return .retry(.unavailable(errorMessage(data)))
        default: return .fail(.rejected(status: status, message: errorMessage(data)))
        }
    }

    /// El texto del campo `error` de Ollama, o el principio del cuerpo si no es JSON.
    static func errorMessage(_ data: Data) -> String {
        (try? JSONDecoder().decode(JSONValue.self, from: data))?["error"]?.stringValue
            ?? String(decoding: data.prefix(300), as: UTF8.self)
    }

    public static func parse(_ data: Data) throws -> LLMResponse {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw LLMError.badResponse(String(decoding: data.prefix(300), as: UTF8.self))
        }
        if json["done_reason"]?.stringValue == "length" { throw LLMError.truncated }
        let text = json["message"]?["content"]?.stringValue ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.badResponse("no message content")
        }
        return LLMResponse(
            text: text,
            usage: TokenUsage(inputTokens: json["prompt_eval_count"]?.intValue ?? 0,
                              outputTokens: json["eval_count"]?.intValue ?? 0),
            model: json["model"]?.stringValue ?? "")
    }
}

/// Lo que sabe hacer un modelo de Ollama, según `/api/show`.
public struct OllamaCapabilities: Sendable, Equatable {
    public var vision: Bool
    public var thinking: Bool
    /// El contexto máximo que admite el modelo, si Ollama lo dice.
    public var contextLength: Int?

    public init(vision: Bool, thinking: Bool, contextLength: Int? = nil) {
        self.vision = vision
        self.thinking = thinking
        self.contextLength = contextLength
    }
}

/// Las capacidades, una vez preguntadas.
private actor CapabilitiesCache {
    private(set) var value: OllamaCapabilities?

    func store(_ capabilities: OllamaCapabilities) { value = capabilities }
}

/// El mayor contexto pedido hasta ahora. Todos salen de los tamaños que admite el modelo, así que el mayor también.
private actor ContextFloor {
    private var size = 0

    func raise(to needed: Int) -> Int {
        size = max(size, needed)
        return size
    }
}

/// Convierte «no hay nadie escuchando» en `LLMError.localServerUnreachable`, que `sendWithRetry` no reintenta.
private struct RefusalTransport: HTTPTransport {
    let base: any HTTPTransport
    let address: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await base.send(request)
        } catch let error as URLError where [.cannotConnectToHost, .cannotFindHost].contains(error.code) {
            throw LLMError.localServerUnreachable(address)
        }
    }
}
