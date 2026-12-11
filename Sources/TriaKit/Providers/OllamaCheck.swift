import Foundation

/// Si Ollama está listo para leer con un modelo: lo equivalente a comprobar una clave, sin enviar documentos.
public enum OllamaCheck: Equatable, Sendable {
    case ready
    /// No responde nadie, o lo que responde no es Ollama.
    case serverDown
    /// Ollama responde, pero ese modelo no está descargado.
    case modelMissing

    /// Una sola petición a la lista de modelos (`GET /api/tags`), con 10 s de plazo y sin reintentos.
    public static func check(server: OllamaServer, model: String,
                             transport: any HTTPTransport = URLSessionTransport()) async -> OllamaCheck {
        var request = URLRequest(url: server.baseURL.appendingPathComponent("api/tags"))
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        guard let (data, response) = try? await transport.send(request), (200..<300).contains(response.statusCode),
              let models = (try? JSONDecoder().decode(JSONValue.self, from: data))?["models"]?.arrayValue else {
            return .serverDown
        }
        let names = Set(models.flatMap { [$0["name"]?.stringValue, $0["model"]?.stringValue].compactMap { $0 } })
        // Sin etiqueta, Ollama entiende `:latest`.
        let wanted = model.contains(":") ? [model] : [model, model + ":latest"]
        return wanted.contains(where: names.contains) ? .ready : .modelMissing
    }
}
