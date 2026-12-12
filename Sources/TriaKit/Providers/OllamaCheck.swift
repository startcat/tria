import Foundation

/// Si Ollama está listo para leer con un modelo: lo equivalente a comprobar una clave, sin enviar documentos.
public enum OllamaCheck: Equatable, Sendable {
    case ready
    /// No responde nadie, o lo que responde no es Ollama.
    case serverDown
    /// Ollama responde, pero ese modelo no está descargado.
    case modelMissing
    /// Es un modelo «cloud»: lo ejecuta ollama.com, no este Mac.
    case modelIsCloud

    /// Una sola petición a la lista de modelos (`GET /api/tags`), con 10 s de plazo y sin reintentos.
    public static func check(server: OllamaServer, model: String,
                             transport: any HTTPTransport = URLSessionTransport()) async -> OllamaCheck {
        if OllamaProvider.isCloudModelName(model) { return .modelIsCloud }
        var request = URLRequest(url: server.baseURL.appendingPathComponent("api/tags"))
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        guard let (data, response) = try? await transport.send(request), (200..<300).contains(response.statusCode),
              let models = (try? JSONDecoder().decode(JSONValue.self, from: data))?["models"]?.arrayValue else {
            return .serverDown
        }
        // Un modelo remoto lleva `remote_host` o `remote_model` aunque su nombre no diga `cloud`.
        let wantedNames = model.contains(":") ? [model] : [model, model + ":latest"]
        if models.contains(where: { entry in
            let name = entry["name"]?.stringValue ?? entry["model"]?.stringValue
            return name.map(wantedNames.contains) == true && OllamaProvider.isRemote(entry)
        }) { return .modelIsCloud }
        let names = Set(models.flatMap { [$0["name"]?.stringValue, $0["model"]?.stringValue].compactMap { $0 } })
        // Sin etiqueta, Ollama entiende `:latest`.
        let wanted = model.contains(":") ? [model] : [model, model + ":latest"]
        return wanted.contains(where: names.contains) ? .ready : .modelMissing
    }
}
