import Foundation
import Testing
@testable import TriaKit

@Test(arguments: [
    ([:], "http://127.0.0.1:11434", true),
    (["OLLAMA_HOST": ""], "http://127.0.0.1:11434", true),
    (["OLLAMA_HOST": "  "], "http://127.0.0.1:11434", true),
    (["OLLAMA_HOST": "0.0.0.0"], "http://0.0.0.0:11434", true),
    (["OLLAMA_HOST": "localhost:8080"], "http://localhost:8080", true),
    (["OLLAMA_HOST": "[::1]:11434"], "http://[::1]:11434", true),
    (["OLLAMA_HOST": "http://127.0.0.1:11434/"], "http://127.0.0.1:11434", true),
    (["OLLAMA_HOST": "127.0.0.2"], "http://127.0.0.2:11434", true),
    (["OLLAMA_HOST": "https://ollama.example.net"], "https://ollama.example.net", false),
    (["OLLAMA_HOST": "192.168.1.10:11434"], "http://192.168.1.10:11434", false),
    (["OLLAMA_HOST": "http://nas.local"], "http://nas.local", false),
] as [([String: String], String, Bool)])
func readsTheServerAddress(environment: [String: String], display: String, isLocal: Bool) {
    let server = OllamaServer(environment: environment)
    #expect(server.display == display)
    #expect(server.isLocal == isLocal)
}

@Test func defaultsToThisMac() {
    #expect(OllamaServer(environment: [:]).baseURL == OllamaServer.defaultURL)
    #expect(OllamaServer(baseURL: URL(string: "http://localhost:9/")!).display == "http://localhost:9")
}
