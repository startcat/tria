import Foundation

/// Cliente de la API propia de Ollama (`/api/chat`), no la compatible con OpenAI: solo esta deja fijar el contexto en
/// cada petición. Sin clave; los documentos no salen del Mac salvo que `OLLAMA_HOST` apunte a otra máquina.
public struct OllamaProvider: LLMProvider {
    public let id = ProviderID.ollama
    public let model: String
    public let server: OllamaServer
    private let transport: any HTTPTransport
    private let policy: RetryPolicy

    /// Los contextos que se piden, de menor a mayor. Casi todas las peticiones caben en el primero, así que el valor no
    /// cambia dentro de un lote: si cambiara, Ollama recargaría el modelo.
    static let contextSizes = [16_384, 32_768, 65_536]
    /// Lo que cuenta una imagen al estimar, por lo alto.
    static let tokensPerImage = 1_500
    /// Plazo por petición: la primera carga del modelo y los Macs lentos tardan minutos, no segundos.
    static let timeout: TimeInterval = 600
    /// Que el modelo siga cargado entre documentos de un lote.
    static let keepAlive = "30m"

    private let capabilitiesCache = CapabilitiesCache()

    public init(server: OllamaServer, model: String = ProviderID.ollama.defaultModel,
                transport: any HTTPTransport = URLSessionTransport(), policy: RetryPolicy = .init(maxAttempts: 2)) {
        self.server = server
        self.model = model
        // Una conexión rechazada sale como error propio y `sendWithRetry` no la reintenta: no es un corte pasajero.
        self.transport = RefusalTransport(base: transport, address: server.display)
        self.policy = policy
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let contextSize = try Self.contextSize(for: request)
        let capabilities = try await capabilities()
        var urlRequest = jsonRequest(path: "api/chat", timeout: Self.timeout)
        urlRequest.httpBody = try body(for: request, contextSize: contextSize, capabilities: capabilities).encodedData()
        let model = model
        let data = try await sendWithRetry(urlRequest, transport: transport, policy: policy) { status, data in
            Self.classify(status: status, data: data, model: model)
        }
        return try Self.parse(data)
    }

    /// Lo que sabe hacer el modelo, preguntado una vez por proveedor (`/api/show`). Si Ollama no responde o falta el
    /// modelo, se dice ya; cualquier otro fallo se toma como «sin visión ni razonamiento» y se sigue.
    func capabilities() async throws -> OllamaCapabilities {
        if let known = await capabilitiesCache.value { return known }
        var urlRequest = jsonRequest(path: "api/show", timeout: 30)
        urlRequest.httpBody = try (["model": .string(model)] as JSONValue).encodedData()
        var found = OllamaCapabilities(vision: false, thinking: false)
        do {
            let (data, response) = try await transport.send(urlRequest)
            switch Self.classify(status: response.statusCode, data: data, model: model) {
            case .success:
                let names = (try? JSONDecoder().decode(JSONValue.self, from: data))?["capabilities"]?.arrayValue?
                    .compactMap(\.stringValue) ?? []
                found = OllamaCapabilities(vision: names.contains("vision"), thinking: names.contains("thinking"))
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
        await capabilitiesCache.store(found)
        return found
    }

    private func jsonRequest(path: String, timeout: TimeInterval) -> URLRequest {
        var urlRequest = URLRequest(url: server.baseURL.appendingPathComponent(path))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return urlRequest
    }

    /// El menor contexto en que cabe la petición con su salida. Se estima por lo alto (unos 3 bytes por token) para no
    /// clasificar nunca con el prompt recortado: si no cabe ni en el mayor, no se envía.
    public static func contextSize(for request: LLMRequest) throws -> Int {
        let bytes = request.system.utf8.count + request.cachedContext.utf8.count + request.userText.utf8.count
            + ((try? request.schema.encodedData())?.count ?? 0)
        let estimated = (bytes + 2) / 3 + tokensPerImage * request.images.count
        guard let size = contextSizes.first(where: { $0 >= estimated + request.maxOutputTokens }) else {
            throw LLMError.contextTooSmall(estimated)
        }
        return size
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

    public init(vision: Bool, thinking: Bool) {
        self.vision = vision
        self.thinking = thinking
    }
}

/// Las capacidades, una vez preguntadas.
private actor CapabilitiesCache {
    private(set) var value: OllamaCapabilities?

    func store(_ capabilities: OllamaCapabilities) { value = capabilities }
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
