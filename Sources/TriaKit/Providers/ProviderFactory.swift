import Foundation

public enum ProviderFactory {
    /// Con Ollama no hay clave (`apiKey` se ignora) y la dirección sale de `OLLAMA_HOST` en `environment`.
    public static func make(_ provider: ProviderID, model: String, apiKey: String,
                            transport: any HTTPTransport = URLSessionTransport(),
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> any LLMProvider {
        switch provider {
        case .anthropic: return AnthropicProvider(apiKey: apiKey, model: model, transport: transport)
        case .openai: return OpenAIProvider(apiKey: apiKey, model: model, transport: transport)
        case .ollama: return OllamaProvider(server: OllamaServer(environment: environment), model: model, transport: transport)
        }
    }
}
