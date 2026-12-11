import Foundation
import Testing
import TriaTestSupport
@testable import TriaKit

private let okResponse = """
{"model":"qwen3:8b","created_at":"2026-12-11T10:00:00Z",
 "message":{"role":"assistant","content":"{\\"action\\":\\"pending\\"}"},
 "done":true,"done_reason":"stop","prompt_eval_count":2000,"eval_count":60}
"""

private func request(userText: String = "DOC", images: [LLMImage] = []) -> LLMRequest {
    LLMRequest(system: "SYSTEM", cachedContext: "RULES+TREE", userText: userText, images: images,
               schemaName: "proposal", schema: ["type": "object"], maxOutputTokens: 4096)
}

private func provider(_ transport: StubTransport) -> OllamaProvider {
    OllamaProvider(server: OllamaServer(environment: [:]), model: "qwen3:8b", transport: transport, policy: .immediate)
}

/// La petición de chat que se envió (la última a `/api/chat`).
private func chatBody(_ transport: StubTransport) async -> JSONValue? {
    let requests = await transport.requests
    guard let sent = requests.last(where: { $0.url?.path == "/api/chat" }), let data = sent.httpBody else { return nil }
    return try? JSONDecoder().decode(JSONValue.self, from: data)
}

@Test func buildsTheChatRequest() async throws {
    let transport = StubTransport([.http(200, okResponse)])
    _ = try await provider(transport).complete(request())

    let requests = await transport.requests
    let sent = try #require(requests.last)
    #expect(sent.url?.absoluteString == "http://127.0.0.1:11434/api/chat")
    #expect(sent.httpMethod == "POST")
    #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(sent.timeoutInterval == 600)
    let body = try #require(await chatBody(transport))
    #expect(body["model"] == "qwen3:8b")
    #expect(body["stream"] == false)
    #expect(body["keep_alive"] == "30m")
    #expect(body["format"] == ["type": "object"])
    #expect(body["options"]?["num_ctx"] == 16384)
    #expect(body["options"]?["temperature"] == 0)
    #expect(body["options"]?["num_predict"] == 4096)
    let messages = try #require(body["messages"]?.arrayValue)
    #expect(messages.count == 2)
    #expect(messages[0]["role"] == "system")
    #expect(messages[0]["content"] == "SYSTEM\n\nRULES+TREE")
    #expect(messages[1]["role"] == "user")
    #expect(messages[1]["content"] == "DOC")
}

@Test func readsTextAndUsage() async throws {
    let response = try await provider(StubTransport([.http(200, okResponse)])).complete(request())
    #expect(response.text == "{\"action\":\"pending\"}")
    #expect(response.usage == TokenUsage(inputTokens: 2000, outputTokens: 60))
    #expect(response.model == "qwen3:8b")
}

@Test func lengthStopIsTruncated() async {
    let cut = okResponse.replacingOccurrences(of: "\"done_reason\":\"stop\"", with: "\"done_reason\":\"length\"")
    await #expect(throws: LLMError.truncated) {
        _ = try await provider(StubTransport([.http(200, cut)])).complete(request())
    }
}

@Test func emptyContentIsBadResponse() async {
    let empty = #"{"model":"qwen3:8b","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"#
    await #expect {
        _ = try await provider(StubTransport([.http(200, empty)])).complete(request())
    } throws: { error in
        if case LLMError.badResponse = error { return true }
        return false
    }
}

@Test func picksTheSmallestContextThatFits() throws {
    #expect(try OllamaProvider.contextSize(for: request()) == 16384)
    #expect(try OllamaProvider.contextSize(for: request(userText: String(repeating: "a", count: 30_000))) == 16384)
    #expect(try OllamaProvider.contextSize(for: request(userText: String(repeating: "a", count: 60_000))) == 32768)
    #expect(try OllamaProvider.contextSize(for: request(userText: String(repeating: "a", count: 150_000))) == 65536)
}

@Test func imagesCountTowardsTheContext() throws {
    let images = [LLMImage(jpeg: Data([0xFF, 0xD8])), LLMImage(jpeg: Data([0xFF, 0xD8]))]
    // 34.000 caracteres son ~11.334 tokens: con la salida caben en 16.384, pero no con dos imágenes más.
    let text = String(repeating: "a", count: 34_000)
    #expect(try OllamaProvider.contextSize(for: request(userText: text)) == 16384)
    #expect(try OllamaProvider.contextSize(for: request(userText: text, images: images)) == 32768)
}

@Test func refusesWhatDoesNotFitAndSendsNothing() async {
    let transport = StubTransport([.http(200, okResponse)])
    await #expect {
        _ = try await provider(transport).complete(request(userText: String(repeating: "a", count: 200_000)))
    } throws: { error in
        if case LLMError.contextTooSmall(let tokens) = error { return tokens > 65536 }
        return false
    }
    #expect(await transport.requests.isEmpty)
}

@Test func factoryMakesOllamaWithoutKey() {
    let made = ProviderFactory.make(.ollama, model: "m", apiKey: "", environment: ["OLLAMA_HOST": "localhost:9"])
    let ollama = made as? OllamaProvider
    #expect(ollama?.server.display == "http://localhost:9")
    #expect(made.model == "m")
    #expect(made.id == .ollama)
}

@Test func ollamaNeedsNoKeyAndReadsOneAtATime() {
    #expect(!ProviderID.ollama.needsKey)
    #expect(ProviderID.anthropic.needsKey && ProviderID.openai.needsKey)
    #expect(ProviderID.ollama.concurrency == 1)
    #expect(ProviderID.anthropic.concurrency == 4 && ProviderID.openai.concurrency == 4)
    #expect(ProviderID(rawValue: "ollama") == .ollama)
}

@Test func localFailuresStopTheBatch() {
    #expect(LLMError.localServerUnreachable("http://127.0.0.1:11434").isFatal)
    #expect(LLMError.localModelMissing("qwen3:8b").isFatal)
    #expect(LLMError.contextTooSmall(70_000).isFatal)
}
