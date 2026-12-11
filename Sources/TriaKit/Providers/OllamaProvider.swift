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

    public init(server: OllamaServer, model: String = ProviderID.ollama.defaultModel,
                transport: any HTTPTransport = URLSessionTransport(), policy: RetryPolicy = .init(maxAttempts: 2)) {
        self.server = server
        self.model = model
        self.transport = transport
        self.policy = policy
    }

    public func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let contextSize = try Self.contextSize(for: request)
        var urlRequest = URLRequest(url: server.baseURL.appendingPathComponent("api/chat"))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = Self.timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try body(for: request, contextSize: contextSize).encodedData()
        let model = model
        let data = try await sendWithRetry(urlRequest, transport: transport, policy: policy) { status, data in
            Self.classify(status: status, data: data, model: model)
        }
        return try Self.parse(data)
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

    func body(for request: LLMRequest, contextSize: Int) -> JSONValue {
        [
            "model": .string(model),
            "messages": [
                ["role": "system", "content": .string(request.system + "\n\n" + request.cachedContext)],
                ["role": "user", "content": .string(request.userText)],
            ],
            "format": request.schema,
            "stream": false,
            "keep_alive": .string(Self.keepAlive),
            "options": ["num_ctx": .int(contextSize), "temperature": 0, "num_predict": .int(request.maxOutputTokens)],
        ]
    }

    public static func classify(status: Int, data: Data, model: String) -> RetryDecision {
        switch status {
        case 200..<300: return .success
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
