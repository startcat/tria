import Foundation
import Testing
import TriaTestSupport
@testable import TriaKit

private let server = OllamaServer(environment: [:])

@Test func readyWhenTheModelIsListed() async throws {
    let transport = StubTransport([.http(200, #"{"models":[{"name":"qwen3:8b","model":"qwen3:8b"}]}"#)])
    #expect(await OllamaCheck.check(server: server, model: "qwen3:8b", transport: transport) == .ready)
    let sent = try #require(await transport.requests.first)
    #expect(sent.url?.absoluteString == "http://127.0.0.1:11434/api/tags")
    #expect(sent.httpMethod == "GET")
    #expect(sent.timeoutInterval == 10)
}

@Test func untaggedModelMatchesLatest() async {
    let transport = StubTransport([.http(200, #"{"models":[{"name":"qwen3:latest"}]}"#)])
    #expect(await OllamaCheck.check(server: server, model: "qwen3", transport: transport) == .ready)
}

@Test func modelMissingWhenNotListed() async {
    let transport = StubTransport([.http(200, #"{"models":[{"name":"llama3:latest"}]}"#)])
    #expect(await OllamaCheck.check(server: server, model: "qwen3:8b", transport: transport) == .modelMissing)
}

@Test func serverDownWhenNothingAnswers() async {
    let transport = StubTransport([.network(.cannotConnectToHost)])
    #expect(await OllamaCheck.check(server: server, model: "qwen3:8b", transport: transport) == .serverDown)
    #expect(await transport.requests.count == 1)
}

@Test func foreignAnswerIsServerDown() async {
    let transport = StubTransport([.http(404, "<html>Not Found</html>")])
    #expect(await OllamaCheck.check(server: server, model: "qwen3:8b", transport: transport) == .serverDown)
}

@Test func cloudNameIsReportedWithoutAskingTheServer() async {
    let transport = StubTransport([.http(200, #"{"models":[{"name":"gemma4:cloud"}]}"#)])
    #expect(await OllamaCheck.check(server: server, model: "gemma4:cloud", transport: transport) == .modelIsCloud)
}

@Test func remoteFieldsInTagsMeanCloud() async {
    let tags = #"{"models":[{"name":"mi-modelo:7b","remote_host":"https://ollama.com:443","remote_model":"x"}]}"#
    #expect(await OllamaCheck.check(server: server, model: "mi-modelo:7b",
                                    transport: StubTransport([.http(200, tags)])) == .modelIsCloud)
    let onlyModel = #"{"models":[{"name":"mi-modelo:7b","remote_model":"x"}]}"#
    #expect(await OllamaCheck.check(server: server, model: "mi-modelo:7b",
                                    transport: StubTransport([.http(200, onlyModel)])) == .modelIsCloud)
}

@Test func localModelWithEmptyRemoteFieldsIsReady() async {
    let tags = #"{"models":[{"name":"qwen3:8b","remote_host":"","remote_model":""}]}"#
    #expect(await OllamaCheck.check(server: server, model: "qwen3:8b",
                                    transport: StubTransport([.http(200, tags)])) == .ready)
}
