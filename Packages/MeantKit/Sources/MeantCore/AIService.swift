import Foundation

/// A service that turns speech into a task with the user's own API key.
public enum AIService: String, CaseIterable, Identifiable, Codable, Sendable {
    case anthropic, openAI, google, openRouter
    /// Any other address with the OpenAI API: Groq, DeepSeek, Ollama, LM Studio.
    case custom = "openAICompatible"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .anthropic: "Claude"
        case .openAI: "OpenAI"
        case .google: "Gemini"
        case .openRouter: "OpenRouter"
        case .custom: String(localized: "Another service")
        }
    }

    /// `nil`: the user enters the address.
    public var baseURL: URL? {
        switch self {
        case .anthropic: URL(string: "https://api.anthropic.com/v1/")
        case .openAI: URL(string: "https://api.openai.com/v1/")
        case .google: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/")
        case .openRouter: URL(string: "https://openrouter.ai/api/v1/")
        case .custom: nil
        }
    }

    /// Models worth choosing from, the recommended one first. A dictation is a short text and the answer is waited for,
    /// so a fast and cheap model comes first. Prices are from the price lists of December 2026, in dollars per million tokens.
    public var suggestedModels: [SuggestedModel] {
        switch self {
        case .anthropic: [
            .init("claude-haiku-5-5", "Haiku 5.5", .recommended, input: 0.1, output: 0.5),
            .init("claude-sonnet-5-6", "Sonnet 5.6", .smarter, input: 2, output: 10),
            .init("claude-opus-5-6", "Opus 5.6", .smartest, input: 4, output: 20)]
        case .openAI: [
            .init("gpt-6-luna", "GPT-6 Luna", .recommended, input: 0.1, output: 0.5),
            .init("gpt-6.1-terra", "GPT-6.1 Terra", .smarter, input: 1, output: 5),
            .init("gpt-6.2-sol", "GPT-6.2 Sol", .smartest, input: 2, output: 10)]
        case .google: [
            .init("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite", .recommended, input: 0.3, output: 2.5),
            .init("gemini-3.8-flash", "Gemini 3.8 Flash", .smarter, input: 0.825, output: 4.125),
            .init("gemini-4-neon", "Gemini 4 Neon", .smartest, input: 3, output: 15)]
        case .openRouter: [
            .init("anthropic/claude-haiku-5.5", "Claude Haiku 5.5", .recommended, input: 0.1, output: 0.5),
            .init("openai/gpt-6-luna", "GPT-6 Luna", .alternative, input: 0.1, output: 0.5),
            .init("anthropic/claude-sonnet-5.6", "Claude Sonnet 5.6", .smarter, input: 2, output: 10)]
        case .custom: []
        }
    }

    public var defaultModel: String { suggestedModels.first?.id ?? "" }

    /// Where the user gets a key.
    public var keyPage: URL? {
        switch self {
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .google: URL(string: "https://aistudio.google.com/apikey")
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")
        case .custom: nil
        }
    }

    /// The beginning of its keys, to show what to look for.
    public var keyExample: String {
        switch self {
        case .anthropic: "sk-ant-…"
        case .openAI: "sk-proj-…"
        case .google: "AIza…"
        case .openRouter: "sk-or-…"
        case .custom: ""
        }
    }

    /// The service a key belongs to, if its beginning gives it away.
    public static func recognize(_ key: String) -> AIService? {
        if key.hasPrefix("sk-ant-") { return .anthropic }
        if key.hasPrefix("sk-or-") { return .openRouter }
        if key.hasPrefix("AIza") || key.hasPrefix("AQ.") { return .google }
        // A bare "sk-" is not enough: DeepSeek and others use it too.
        if key.hasPrefix("sk-proj-") || key.hasPrefix("sk-svcacct-") { return .openAI }
        return nil
    }

    /// `false` for a key that surely belongs elsewhere: it must not be sent to this service.
    public func accepts(_ key: String) -> Bool {
        switch self {
        case .anthropic: key.hasPrefix("sk-ant-")
        case .openRouter: key.hasPrefix("sk-or-")
        case .openAI: key.hasPrefix("sk-") && (Self.recognize(key) ?? .openAI) == .openAI
        case .google: !key.hasPrefix("sk-")
        case .custom: true
        }
    }

    /// Models that write text, out of everything the service offers.
    func writesText(_ model: String) -> Bool {
        let other = ["image", "audio", "realtime", "transcribe", "tts", "embedding", "live", "search", "codex", "veo", "imagen", "robotics", "computer-use"]
        switch self {
        // Dated copies and "pro" models, which Chat Completions does not serve, only make the list longer.
        case .openAI: return model.hasPrefix("gpt-") && !other.contains(where: model.contains) && !model.contains(/-pro\b|-\d{4}(-|$)/)
        case .google: return model.hasPrefix("gemini-") && !other.contains(where: model.contains)
        case .openRouter: return !model.hasSuffix(":batch")
        case .anthropic, .custom: return true
        }
    }
}

public struct SuggestedModel: Sendable, Identifiable, Equatable {
    public enum Role: Sendable { case recommended, alternative, smarter, smartest }

    public var id: String
    public var title: String
    public var role: Role
    /// Dollars for a thousand ordinary dictations: the rules and half a minute of speech go in, a short message comes out.
    public var pricePerThousand: Double

    init(_ id: String, _ title: String, _ role: Role, input: Double, output: Double) {
        self.id = id
        self.title = title
        self.role = role
        pricePerThousand = (2_900 * input + 250 * output) / 1_000
    }
}
