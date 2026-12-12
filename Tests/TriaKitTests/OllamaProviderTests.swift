import Foundation
import Testing
import TriaTestSupport
@testable import TriaKit

private let okResponse = """
{"model":"qwen3:8b","created_at":"2026-12-11T10:00:00Z",
 "message":{"role":"assistant","content":"{\\"action\\":\\"pending\\"}"},
 "done":true,"done_reason":"stop","prompt_eval_count":2000,"eval_count":60}
"""

/// `/api/show` de un modelo sin visión ni razonamiento: la primera petición de cada proveedor.
private let showPlain = #"{"capabilities":["completion"]}"#
private let notFound = #"{"error":"model \"qwen3:8b\" not found, try pulling it first"}"#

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
    let transport = StubTransport([.http(200, showPlain), .http(200, okResponse)])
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
    #expect(body["keep_alive"] == "5m")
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
    let response = try await provider(StubTransport([.http(200, showPlain), .http(200, okResponse)])).complete(request())
    #expect(response.text == "{\"action\":\"pending\"}")
    #expect(response.usage == TokenUsage(inputTokens: 2000, outputTokens: 60))
    #expect(response.model == "qwen3:8b")
}

@Test func lengthStopIsTruncated() async {
    let cut = okResponse.replacingOccurrences(of: "\"done_reason\":\"stop\"", with: "\"done_reason\":\"length\"")
    await #expect(throws: LLMError.truncated) {
        _ = try await provider(StubTransport([.http(200, showPlain), .http(200, cut)])).complete(request())
    }
}

@Test func emptyContentIsBadResponse() async {
    let empty = #"{"model":"qwen3:8b","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"#
    await #expect {
        _ = try await provider(StubTransport([.http(200, showPlain), .http(200, empty)])).complete(request())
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
    let transport = StubTransport([.http(200, showPlain), .http(200, okResponse)])
    await #expect {
        _ = try await provider(transport).complete(request(userText: String(repeating: "a", count: 200_000)))
    } throws: { error in
        if case LLMError.contextTooSmall(let needed, let limit) = error { return needed > 65536 && limit == 65536 }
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
    #expect(LLMError.contextTooSmall(needed: 70_000, limit: 65_536).isFatal)
}

// MARK: - Errores, imágenes y razonamiento

@Test func refusedConnectionIsUnreachableWithoutRetry() async {
    let transport = StubTransport([.network(.cannotConnectToHost)])
    await #expect(throws: LLMError.localServerUnreachable("http://127.0.0.1:11434")) {
        _ = try await provider(transport).complete(request())
    }
    #expect(await transport.requests.count == 1)
}

@Test func refusedChatIsUnreachableWithoutRetry() async {
    let transport = StubTransport([.http(200, showPlain), .network(.cannotConnectToHost)])
    await #expect(throws: LLMError.localServerUnreachable("http://127.0.0.1:11434")) {
        _ = try await provider(transport).complete(request())
    }
    #expect(await transport.requests.count == 2)
}

@Test func missingModelIs404FromOllama() async {
    await #expect(throws: LLMError.localModelMissing("qwen3:8b")) {
        _ = try await provider(StubTransport([.http(404, notFound)])).complete(request())
    }
    await #expect(throws: LLMError.localModelMissing("qwen3:8b")) {
        _ = try await provider(StubTransport([.http(200, showPlain), .http(404, notFound)])).complete(request())
    }
}

@Test func foreign404IsRejected() async {
    let html = "<html>Not Found</html>"
    await #expect {
        _ = try await provider(StubTransport([.http(404, html), .http(404, html)])).complete(request())
    } throws: { error in
        if case LLMError.rejected(let status, _) = error { return status == 404 }
        return false
    }
}

@Test func serverErrorRetriesOnceThenUnavailable() async {
    let transport = StubTransport([.http(200, showPlain), .http(500, #"{"error":"out of memory"}"#),
                                   .http(500, #"{"error":"out of memory"}"#)])
    let twice = OllamaProvider(server: OllamaServer(environment: [:]), model: "qwen3:8b", transport: transport,
                               policy: RetryPolicy(maxAttempts: 2, sleep: { _ in }))
    await #expect(throws: LLMError.unavailable("out of memory")) {
        _ = try await twice.complete(request())
    }
    #expect(await transport.requests.filter { $0.url?.path == "/api/chat" }.count == 2)
}

@Test func asksTheModelForItsCapabilities() async throws {
    let transport = StubTransport([.http(200, showPlain), .http(200, okResponse)])
    _ = try await provider(transport).complete(request())
    let show = try #require(await transport.requests.first)
    #expect(show.url?.absoluteString == "http://127.0.0.1:11434/api/show")
    #expect(show.httpMethod == "POST")
    let body = try JSONDecoder().decode(JSONValue.self, from: try #require(show.httpBody))
    #expect(body["model"] == "qwen3:8b")
}

@Test func sendsImagesOnlyToVisionModels() async throws {
    let images = [LLMImage(jpeg: Data([0xFF, 0xD8]))]
    let plain = StubTransport([.http(200, showPlain), .http(200, okResponse)])
    _ = try await provider(plain).complete(request(images: images))
    #expect(await chatBody(plain)?["messages"]?.arrayValue?[1]["images"] == nil)

    let vision = StubTransport([.http(200, #"{"capabilities":["completion","vision"]}"#), .http(200, okResponse)])
    _ = try await provider(vision).complete(request(images: images))
    #expect(await chatBody(vision)?["messages"]?.arrayValue?[1]["images"] == ["/9g="])
}

@Test func disablesThinkingOnlyWhereItExists() async throws {
    let thinking = StubTransport([.http(200, #"{"capabilities":["completion","thinking"]}"#), .http(200, okResponse)])
    _ = try await provider(thinking).complete(request())
    #expect(await chatBody(thinking)?["think"] == false)

    let plain = StubTransport([.http(200, showPlain), .http(200, okResponse)])
    _ = try await provider(plain).complete(request())
    #expect(await chatBody(plain)?["think"] == nil)
}

@Test func showFailureMeansNoExtras() async throws {
    let transport = StubTransport([.http(500, #"{"error":"boom"}"#), .http(200, okResponse)])
    let response = try await provider(transport).complete(request(images: [LLMImage(jpeg: Data([0xFF, 0xD8]))]))
    #expect(response.text == "{\"action\":\"pending\"}")
    let body = await chatBody(transport)
    #expect(body?["think"] == nil)
    #expect(body?["messages"]?.arrayValue?[1]["images"] == nil)
}

@Test func asksCapabilitiesOncePerProvider() async throws {
    let transport = StubTransport([.http(200, showPlain), .http(200, okResponse), .http(200, okResponse)])
    let ollama = provider(transport)
    _ = try await ollama.complete(request())
    _ = try await ollama.complete(request())
    #expect(await transport.requests.filter { $0.url?.path == "/api/show" }.count == 1)
}

@Test func acceptsImagesOnlyWithVision() async {
    #expect(await provider(StubTransport([.http(200, showPlain)])).acceptsImages() == false)
    #expect(await provider(StubTransport([.http(200, #"{"capabilities":["vision"]}"#)])).acceptsImages())
    // Si Ollama no responde, se preparan imágenes: la primera petición dará el error sin guardar nada como «sin texto».
    #expect(await provider(StubTransport([.network(.cannotConnectToHost)])).acceptsImages())
    #expect(await provider(StubTransport([.http(404, notFound)])).acceptsImages())
}

// MARK: - Nunca recortado: cifras, imágenes y el límite del modelo

@Test func digitsAndPunctuationCountAsWholeTokens() throws {
    // Los tokenizadores cuentan cada cifra como un token: un extracto de un extracto bancario no puede quedarse corto.
    let digits = String(repeating: "0123456789", count: 3_000)
    #expect(try OllamaProvider.contextSize(for: request(userText: digits)) == 65536)
    let figures = String(repeating: "12,50;", count: 5_000)
    #expect(try OllamaProvider.contextSize(for: request(userText: figures)) == 65536)
}

@Test func anImageCountsGenerously() throws {
    let text = String(repeating: "a", count: 30_000)
    #expect(try OllamaProvider.contextSize(for: request(userText: text)) == 16384)
    #expect(try OllamaProvider.contextSize(for: request(userText: text, images: [LLMImage(jpeg: Data([0xFF, 0xD8]))])) == 32768)
}

private let showWithLimit = #"{"capabilities":["completion"],"model_info":{"general.architecture":"qwen3","qwen3.context_length":40960}}"#

@Test func respectsTheModelsOwnContextLimit() async throws {
    let transport = StubTransport([.http(200, showWithLimit), .http(200, okResponse)])
    _ = try await provider(transport).complete(request(userText: String(repeating: "a", count: 100_000)))
    #expect(await chatBody(transport)?["options"]?["num_ctx"] == 40960)
}

@Test func refusesWhatExceedsTheModelsLimit() async {
    let transport = StubTransport([.http(200, showWithLimit), .http(200, okResponse)])
    await #expect {
        _ = try await provider(transport).complete(request(userText: String(repeating: "a", count: 120_000)))
    } throws: { error in
        if case LLMError.contextTooSmall(let needed, let limit) = error { return needed > 40960 && limit == 40960 }
        return false
    }
    #expect(await transport.requests.filter { $0.url?.path == "/api/chat" }.isEmpty)
}

@Test func aSmallModelLimitIsUsedAsIs() throws {
    #expect(try OllamaProvider.contextSize(for: request(), modelLimit: 8192) == 8192)
    #expect(try OllamaProvider.contextSize(for: request(), modelLimit: 131072) == 16384)
}

@Test func theContextNeverShrinksWithinARun() async throws {
    // Ollama recarga el modelo cada vez que cambia `num_ctx`: tras un documento grande, los pequeños usan el mismo.
    let transport = StubTransport([.http(200, showPlain), .http(200, okResponse), .http(200, okResponse),
                                   .http(200, okResponse)])
    let ollama = provider(transport)
    _ = try await ollama.complete(request())
    #expect(await chatBody(transport)?["options"]?["num_ctx"] == 16384)
    _ = try await ollama.complete(request(userText: String(repeating: "a", count: 50_000)))
    #expect(await chatBody(transport)?["options"]?["num_ctx"] == 32768)
    _ = try await ollama.complete(request())
    #expect(await chatBody(transport)?["options"]?["num_ctx"] == 32768)
}

@Test func aFailedShowIsAskedAgainSoTheModelLimitIsKnown() async throws {
    // Un fallo pasajero de /api/show no deja la ejecución sin el límite del modelo (Ollama recortaría sin avisar).
    let transport = StubTransport([.http(500, #"{"error":"busy"}"#), .http(200, okResponse),
                                   .http(200, showWithLimit), .http(200, okResponse)])
    let ollama = provider(transport)
    _ = try await ollama.complete(request())
    _ = try await ollama.complete(request(userText: String(repeating: "a", count: 100_000)))
    #expect(await chatBody(transport)?["options"]?["num_ctx"] == 40960)
}

// MARK: - Modelos cloud (los ejecuta ollama.com, no este Mac)

@Test func cloudModelNamesAreDetectedByTheirTag() {
    for name in ["gemma4:cloud", "gpt-oss:120b-cloud", "qwen3-coder:480b-cloud", "GPT-OSS:120B-Cloud"] {
        #expect(OllamaProvider.isCloudModelName(name), "\(name)")
    }
    for name in ["cloudy:7b", "gemma4:12b", "gemma4", "cloud:7b", "mi-cloud:latest", "x:cloudy"] {
        #expect(!OllamaProvider.isCloudModelName(name), "\(name)")
    }
}

@Test func cloudErrorIsFatal() {
    #expect(LLMError.localModelIsCloud("gemma4:cloud").isFatal)
}

@Test func cloudModelNameIsRejectedWithoutAskingOllama() async {
    for name in ["gemma4:cloud", "gpt-oss:120b-cloud"] {
        let transport = StubTransport([.http(200, showPlain), .http(200, okResponse)])
        let cloud = OllamaProvider(server: OllamaServer(environment: [:]), model: name, transport: transport,
                                   policy: .immediate)
        await #expect(throws: LLMError.localModelIsCloud(name)) { _ = try await cloud.complete(request()) }
        #expect(await transport.requests.isEmpty)
    }
}

@Test func remoteShowIsRejectedWithoutCallingChat() async {
    for field in ["remote_host", "remote_model"] {
        let show = #"{"capabilities":["completion"],"\#(field)":"https://ollama.com:443"}"#
        let transport = StubTransport([.http(200, show), .http(200, okResponse)])
        await #expect(throws: LLMError.localModelIsCloud("qwen3:8b")) {
            _ = try await provider(transport).complete(request())
        }
        #expect(await transport.requests.allSatisfy { $0.url?.path != "/api/chat" })
    }
}

@Test func emptyRemoteFieldsAreLocal() async throws {
    let show = #"{"capabilities":["completion"],"remote_host":"","remote_model":""}"#
    _ = try await provider(StubTransport([.http(200, show), .http(200, okResponse)])).complete(request())
}
