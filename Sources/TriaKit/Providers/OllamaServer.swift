import Foundation

/// Dónde escucha Ollama. Por defecto, en este Mac; la variable `OLLAMA_HOST` lo cambia con las mismas reglas que el
/// propio Ollama: `host:puerto` o una URL, con el puerto 11434 si no se escribe ni puerto ni esquema.
public struct OllamaServer: Sendable, Equatable {
    public static let defaultURL = URL(string: "http://127.0.0.1:11434")!
    public static let defaultPort = 11434

    public let baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    public init(environment: [String: String]) {
        self.baseURL = Self.parse(environment["OLLAMA_HOST"]) ?? Self.defaultURL
    }

    /// La dirección tal como se enseña al usuario: sin la barra final.
    public var display: String {
        var text = baseURL.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Si los documentos se quedan en este Mac. `0.0.0.0` es la forma de decir «escucha en todas partes» al arrancar
    /// el servidor; desde aquí llega a este mismo Mac.
    public var isLocal: Bool {
        guard let host = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)?.host?.lowercased() else {
            return false
        }
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return bare == "localhost" || bare == "::1" || bare == "0.0.0.0" || bare.hasPrefix("127.")
    }

    private static func parse(_ value: String?) -> URL? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let hasScheme = raw.contains("://")
        guard var components = URLComponents(string: hasScheme ? raw : "http://" + raw),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        if (components.host ?? "").isEmpty { components.host = "127.0.0.1" }
        if !hasScheme && components.port == nil { components.port = defaultPort }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }
}
