import Foundation
import Testing
@testable import MeantCore

/// Answers instead of the network and remembers the requests.
private final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Request { var url: URL; var headers: [String: String]; var body: [String: Any] }
    nonisolated(unsafe) private static var answers: [(Int, String)] = []
    nonisolated(unsafe) private static var received: [Request] = []
    private static let lock = NSLock()

    static func answering(_ list: (Int, String)...) -> URLSessionConfiguration {
        lock.withLock { answers = list; received = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return configuration
    }

    static var requests: [Request] { lock.withLock { received } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let (status, text) = Self.lock.withLock {
            Self.received.append(Request(url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: json))
            return Self.answers.isEmpty ? (500, "") : Self.answers.removeFirst()
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("AI services", .serialized)
struct APIClientTests {
    private let messages = [ChatMessage(.system, "Rules"), ChatMessage(.user, "Speech")]

    private func answer(of client: APIClient) async throws -> (text: String, stats: GenerationStats?) {
        var text = "", stats: GenerationStats?
        for try await event in client.stream(messages, maxTokens: 300) {
            switch event {
            case .text(let piece): text += piece
            case .finished(let value): stats = value
            }
        }
        return (text, stats)
    }

    @Test func claudeStream() async throws {
        let network = FakeServer.answering((200, """
        event: message_start
        data: {"type":"message_start","message":{"usage":{"input_tokens":12,"cache_read_input_tokens":1000}}}

        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}

        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"DO: Fix"}}

        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":" the login."}}

        data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":7}}

        data: {"type":"message_stop"}

        """))
        let client = try #require(APIClient(service: .anthropic, key: "sk-ant-1", model: "claude-haiku-5-5", configuration: network))
        let answer = try await answer(of: client)
        #expect(answer.text == "DO: Fix the login.")
        #expect(answer.stats == GenerationStats(promptTokens: 12, cachedTokens: 1000, outputTokens: 7))
        let request = try #require(FakeServer.requests.first)
        #expect(request.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.headers["x-api-key"] == "sk-ant-1" && request.headers["anthropic-version"] == "2026-10-21" && request.headers["Authorization"] == nil)
        #expect((request.body["output_config"] as? [String: String]) == ["effort": "low"])
        #expect(request.body["temperature"] == nil)
        #expect((request.body["messages"] as? [[String: String]])?.map { $0["role"] } == ["user"], "the rules go into the system field")
    }

    @Test func completionsStream() async throws {
        let network = FakeServer.answering((200, """
        data: {"choices":[{"delta":{"role":"assistant","content":""}}]}

        data: {"choices":[{"delta":{"content":"DO: Почини"}}]}

        data: {"choices":[{"delta":{"content":" вход."},"finish_reason":"stop"}]}

        data: {"choices":[],"usage":{"prompt_tokens":9,"completion_tokens":5}}

        data: [DONE]

        """))
        let client = try #require(APIClient(service: .openAI, key: "sk-proj-1", model: "gpt-6-luna", configuration: network))
        let answer = try await answer(of: client)
        #expect(answer.text == "DO: Почини вход.")
        #expect(answer.stats?.outputTokens == 5)
        let request = try #require(FakeServer.requests.first)
        #expect(request.url.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(request.headers["Authorization"] == "Bearer sk-proj-1")
        #expect(request.body["reasoning_effort"] as? String == "none")
        #expect(request.body["max_completion_tokens"] != nil && request.body["max_tokens"] == nil)
    }

    @Test func settingTheModelRejectsIsDroppedOnce() async throws {
        let done = (200, "data: {\"choices\":[{\"delta\":{\"content\":\"DO: Go.\"}}]}\n\n")
        let network = FakeServer.answering((400, #"{"error":{"message":"Unsupported value: 'none'"}}"#), done, done)
        let client = try #require(APIClient(service: .openAI, key: "sk-1", model: "gpt-6.2-sol", configuration: network))
        #expect(try await answer(of: client).text == "DO: Go.")
        #expect(try await answer(of: client).text == "DO: Go.")
        #expect(FakeServer.requests.map { $0.body["reasoning_effort"] as? String } == ["none", "low", "low"], "the second dictation does not try again")
    }

    @Test func busyServerIsAskedOnceMore() async throws {
        let network = FakeServer.answering((529, #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#),
                                           (200, "data: {\"type\":\"content_block_delta\",\"delta\":{\"text\":\"DO: Go.\"}}\n\n"))
        let client = try #require(APIClient(service: .anthropic, key: "sk-ant-1", model: "claude-haiku-5-5", configuration: network))
        #expect(try await answer(of: client).text == "DO: Go.")
    }

    @Test(arguments: [
        (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, LanguageModelError.keyRejected),
        (402, #"{"type":"error","error":{"type":"billing_error","message":"No credits"}}"#, .noCredits),
        (429, #"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota","code":"insufficient_quota"}}"#, .noCredits),
        (429, #"{"error":{"message":"Rate limit reached","type":"requests","code":"rate_limit_exceeded"}}"#, .busy),
        (404, #"[{"error":{"code":404,"message":"No such model","status":"NOT_FOUND"}}]"#, .http(404, "No such model")),
    ]) func reasonIsClear(status: Int, body: String, expected: LanguageModelError) {
        #expect(APIClient.error(status: status, body: Data(body.utf8)) == expected)
    }

    @Test func refusalIsAnError() async throws {
        let network = FakeServer.answering((200, "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"refusal\"},\"usage\":{\"output_tokens\":1}}\n\n"))
        let client = try #require(APIClient(service: .anthropic, key: "sk-ant-1", model: "claude-haiku-5-5", configuration: network))
        await #expect(throws: LanguageModelError.refused) { try await answer(of: client) }
    }

    @Test func onlyTextModelsAreOffered() async throws {
        let network = FakeServer.answering((200, #"{"data":[{"id":"models/gemini-3.5-flash-lite"},{"id":"models/gemini-embedding-2"},{"id":"models/gemini-2.5-flash-image"},{"id":"models/veo-4"}]}"#))
        let client = try #require(APIClient(service: .google, key: "AIza1", model: "gemini-3.5-flash-lite", configuration: network))
        #expect(try await client.models() == ["gemini-3.5-flash-lite"])
        #expect(FakeServer.requests.first?.url.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/models")
    }

    @Test func wrongKeyIsNoticedByEveryService() async throws {
        let google = try #require(APIClient(service: .google, key: "AIza1", model: "m", configuration: FakeServer.answering((400, #"{"error":{"code":400,"message":"Please pass a valid API key","status":"INVALID_ARGUMENT"}}"#))))
        await #expect(throws: LanguageModelError.keyRejected) { try await google.models() }
        let router = try #require(APIClient(service: .openRouter, key: "sk-or-1", model: "m", configuration: FakeServer.answering((401, "{}"))))
        await #expect(throws: LanguageModelError.keyRejected) { try await router.models() }
        #expect(FakeServer.requests.map(\.url.path) == ["/api/v1/key"], "the public list of models proves nothing")
    }

    @Test func serviceIsKnownByTheKey() {
        #expect(AIService.recognize("sk-ant-api03-x") == .anthropic)
        #expect(AIService.recognize("sk-or-v1-x") == .openRouter)
        #expect(AIService.recognize("sk-proj-x") == .openAI)
        #expect(AIService.recognize("AIzaSyX") == .google)
        #expect(AIService.recognize("sk-0123456789") == nil, "many services use this form")
        #expect(!AIService.anthropic.accepts("sk-proj-x") && !AIService.openAI.accepts("sk-ant-x") && !AIService.google.accepts("sk-x"))
        #expect(AIService.allCases.filter { $0 != .custom }.allSatisfy { $0.baseURL != nil && $0.keyPage != nil && !$0.defaultModel.isEmpty })
    }

    @Test func ownAddress() async throws {
        #expect(APIClient(service: .custom, key: "", model: "qwen3") == nil, "nowhere to send")
        let network = FakeServer.answering((200, "data: {\"choices\":[{\"delta\":{\"content\":\"DO: Go.\"}}]}\n\n"))
        let client = try #require(APIClient(service: .custom, key: "", model: "qwen3", baseURL: URL(string: "http://127.0.0.1:11434/v1"), configuration: network))
        #expect(try await answer(of: client).text == "DO: Go.")
        let request = try #require(FakeServer.requests.first)
        #expect(request.url.absoluteString == "http://127.0.0.1:11434/v1/chat/completions" && request.headers["Authorization"] == nil)
    }
}
