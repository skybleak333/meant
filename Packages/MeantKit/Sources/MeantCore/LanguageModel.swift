import Foundation

public struct GenerationStats: Sendable, Equatable {
    public var promptTokens: Int?
    public var cachedTokens: Int?
    public var outputTokens: Int?
}

public enum LanguageModelEvent: Sendable {
    case text(String)
    case finished(GenerationStats)
}

public protocol LanguageModel: Sendable {
    var name: String { get }
    /// Preparation ahead of time, while the user speaks.
    func prepare() async
    func stream(_ messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<LanguageModelEvent, any Error>
}

public enum LanguageModelError: LocalizedError, Equatable {
    case notConfigured
    case keyRejected
    case noCredits
    case busy
    case refused
    case http(Int, String)
    case emptyAnswer
    case malformedAnswer

    public var errorDescription: String? {
        switch self {
        case .notConfigured: String(localized: "Add an API key in Settings → AI.")
        case .keyRejected: String(localized: "The service doesn’t accept this key. Check that it was copied in full.")
        case .noCredits: String(localized: "The account of this key has no credits left.")
        case .busy: String(localized: "The service is busy or your limit is reached. Try again in a minute.")
        case .refused: String(localized: "The model declined to answer.")
        case .http(let code, let message): String(localized: "The service answered with error \(code): \(message)")
        case .emptyAnswer: String(localized: "The model returned nothing. Try again.")
        case .malformedAnswer: String(localized: "The model’s answer couldn’t be read. Try again.")
        }
    }
}
