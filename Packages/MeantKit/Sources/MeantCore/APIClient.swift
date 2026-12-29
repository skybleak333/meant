import Foundation

/// Talks to an `AIService`: streams answers, lists models, checks the key.
/// Anthropic has the Messages API, all the others have Chat Completions.
public struct APIClient: LanguageModel {
    public let service: AIService
    public let baseURL: URL
    public let model: String
    private let key: String
    private let session: URLSession
    private let settings = AcceptedSettings()

    public var name: String { model }

    /// - Parameter baseURL: for `.custom` only, the others have an address of their own.
    public init?(service: AIService, key: String, model: String, baseURL: URL? = nil, configuration: URLSessionConfiguration = .ephemeral) {
        guard let url = baseURL ?? service.baseURL else { return nil }
        self.service = service
        self.baseURL = url
        self.key = key
        self.model = model
        configuration.urlCache = nil
        // A local server may still be loading its model; a cloud service that is silent for this long is not going to answer.
        configuration.timeoutIntervalForRequest = service == .custom ? 120 : 30
        session = URLSession(configuration: configuration)
    }

    /// Opens the connection while the user speaks. The request is free of charge.
    public func prepare() async {
        _ = try? await session.data(for: request("models"))
    }

    /// Models for this key, or an error if the key does not work. Free of charge.
    public func models() async throws -> [String] {
        // The list of OpenRouter is public: only this address tells whether the key is valid.
        if service == .openRouter { _ = try await get("key") }
        struct List: Decodable {
            struct Model: Decodable { var id: String }
            var data: [Model]
        }
        let data = try await get("models", query: service == .anthropic ? [URLQueryItem(name: "limit", value: "1000")] : [])
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { throw LanguageModelError.malformedAnswer }
        let names = list.data.map { $0.id.hasPrefix("models/") ? String($0.id.dropFirst(7)) : $0.id }.filter(service.writesText)
        // Anthropic puts the newest first by itself, the others keep no order.
        return service == .anthropic ? names : names.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    }

    public func stream(_ messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<LanguageModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let bytes = try await open(messages, maxTokens: maxTokens)
                    var stats = GenerationStats()
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:"),
                              let json = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                        if json["error"] is [String: Any] { throw Self.error(status: 0, body: Data(line.dropFirst(5).utf8)) }
                        if let text = try service == .anthropic ? Self.messagesEvent(json, &stats) : Self.completionsEvent(json, &stats), !text.isEmpty {
                            continuation.yield(.text(text))
                        }
                    }
                    continuation.yield(.finished(stats))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Requests

    /// Remembers which optional settings the model has accepted.
    private actor AcceptedSettings {
        var index = 0
        func move(past failed: Int) { index = max(index, failed + 1) }
    }

    /// Rewriting needs no long reasoning, and every service and model turns it down in its own way.
    /// The first variant the model does not reject with a 400 stays; a rejected request costs nothing.
    private var variants: [[String: any Sendable]] {
        switch service {
        case .anthropic: [["output_config": ["effort": "low"]], [:]]
        case .openAI: [["reasoning_effort": "none"], ["reasoning_effort": "low"], [:]]
        case .google: [["reasoning_effort": "minimal"], ["reasoning_effort": "low"], [:]]
        case .openRouter: [["reasoning": ["effort": "none"]], ["reasoning": ["effort": "minimal"]], [:]]
        // Small open models wander at the usual temperature, the newest cloud ones accept no other.
        case .custom: [["reasoning_effort": "none", "temperature": 0], ["temperature": 0], [:]]
        }
    }

    private func open(_ messages: [ChatMessage], maxTokens: Int) async throws -> URLSession.AsyncBytes {
        while true {
            let index = await settings.index
            do {
                return try await send(body(messages, maxTokens: maxTokens, extra: variants[index]))
            } catch LanguageModelError.http(400, _) where index + 1 < variants.count {
                await settings.move(past: index)
            }
        }
    }

    private func send(_ body: [String: Any]) async throws -> URLSession.AsyncBytes {
        var request = request(service == .anthropic ? "messages" : "chat/completions")
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        var isFirst = true
        while true {
            defer { isFirst = false }
            do {
                let (bytes, response) = try await session.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 { return bytes }
                var data = Data()
                for try await byte in bytes { data.append(byte); if data.count > 20_000 { break } }
                guard status >= 500, isFirst else { throw Self.error(status: status, body: data) }
                try await Task.sleep(for: .milliseconds(500))
            } catch let error as URLError where error.code == .networkConnectionLost && isFirst {
                // The connection opened earlier has gone stale: a new one is made at once.
            }
        }
    }

    private func body(_ messages: [ChatMessage], maxTokens: Int, extra: [String: any Sendable]) -> [String: Any] {
        // Models that think anyway spend this limit on their thoughts too.
        let limit = maxTokens + 4_000
        var body: [String: Any] = ["model": model, "stream": true]
        if service == .anthropic {
            body["max_tokens"] = limit
            body["system"] = [["type": "text", "text": messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n"),
                               "cache_control": ["type": "ephemeral"]]]
            body["messages"] = messages.filter { $0.role != .system }.map { ["role": $0.role.rawValue, "content": $0.content] }
        } else {
            body[service == .openAI ? "max_completion_tokens" : "max_tokens"] = limit
            body["stream_options"] = ["include_usage": true]
            body["messages"] = messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        }
        return body.merging(extra) { $1 }
    }

    private func request(_ path: String, query: [URLQueryItem] = []) -> URLRequest {
        let url = baseURL.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if service == .anthropic {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        let (data, response) = try await session.data(for: request(path, query: query))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return data }
        // Google answers 400 to a wrong key. There is nothing else to be wrong in these requests.
        throw [400, 401, 403].contains(status) ? LanguageModelError.keyRejected : Self.error(status: status, body: data)
    }

    // MARK: - Answers

    private static func messagesEvent(_ json: [String: Any], _ stats: inout GenerationStats) throws -> String? {
        switch json["type"] as? String {
        case "message_start":
            let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
            stats.promptTokens = usage?["input_tokens"] as? Int
            stats.cachedTokens = usage?["cache_read_input_tokens"] as? Int
        case "content_block_delta":
            return (json["delta"] as? [String: Any])?["text"] as? String
        case "message_delta":
            stats.outputTokens = (json["usage"] as? [String: Any])?["output_tokens"] as? Int
            if (json["delta"] as? [String: Any])?["stop_reason"] as? String == "refusal" { throw LanguageModelError.refused }
        default: break
        }
        return nil
    }

    private static func completionsEvent(_ json: [String: Any], _ stats: inout GenerationStats) throws -> String? {
        if let usage = json["usage"] as? [String: Any] {
            stats.promptTokens = usage["prompt_tokens"] as? Int
            stats.outputTokens = usage["completion_tokens"] as? Int
            stats.cachedTokens = (usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int
        }
        guard let choice = (json["choices"] as? [[String: Any]])?.first else { return nil }
        let delta = choice["delta"] as? [String: Any]
        if choice["finish_reason"] as? String == "content_filter" || delta?["refusal"] is String { throw LanguageModelError.refused }
        return delta?["content"] as? String
    }

    /// The reason in the words of the user, not of the protocol.
    static func error(status: Int, body: Data) -> LanguageModelError {
        let json = try? JSONSerialization.jsonObject(with: body)
        // Google wraps the error into a list.
        let object = json as? [String: Any] ?? (json as? [[String: Any]])?.first
        let error = object?["error"] as? [String: Any]
        let kinds = [error?["type"], error?["code"], error?["status"]].compactMap { $0 as? String }
        if status == 402 || kinds.contains("billing_error") || kinds.contains("insufficient_quota") { return .noCredits }
        if status == 401 || kinds.contains("authentication_error") { return .keyRejected }
        if [429, 503, 529].contains(status) || kinds.contains("overloaded_error") { return .busy }
        let message = error?["message"] as? String ?? object?["error"] as? String ?? String(decoding: body.prefix(300), as: UTF8.self)
        return .http(status, String(message.prefix(300)))
    }
}
