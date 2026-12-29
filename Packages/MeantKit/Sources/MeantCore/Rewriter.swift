import Foundation

public struct RewriteRequest: Sendable {
    /// Where the text came from.
    public enum Kind: String, Codable, Sendable { case speech, text }

    public struct Answer: Sendable, Equatable {
        public var question: String
        public var answer: String

        public init(question: String, answer: String) {
            self.question = question
            self.answer = answer
        }
    }

    /// What the person said after they had read the message.
    public struct Addition: Sendable, Equatable {
        /// The message as they left it, perhaps edited by hand.
        public var message: String
        public var text: String
        /// The same words as another recognizer heard them.
        public var alternative: String?

        public init(message: String, text: String, alternative: String? = nil) {
            self.message = message
            self.text = text
            self.alternative = alternative
        }
    }

    public var source: String
    /// The same speech as another recognizer heard it.
    public var alternative: String?
    public var kind: Kind
    public var mode: TargetMode
    /// The language of the speech, if the recognizer named it.
    public var language: String?
    /// `nil`: the language of the speech.
    public var outputLanguage: String?
    public var vocabulary: [String]
    /// What the AI asked about before and what the person answered.
    public var answers: [Answer]
    public var addition: Addition?

    public init(source: String, alternative: String? = nil, kind: Kind = .speech, mode: TargetMode, language: String? = nil, outputLanguage: String? = nil,
                vocabulary: [String] = [], answers: [Answer] = [], addition: Addition? = nil) {
        self.source = source
        self.alternative = alternative
        self.kind = kind
        self.mode = mode
        self.language = language
        self.outputLanguage = outputLanguage
        self.vocabulary = vocabulary
        self.answers = answers
        self.addition = addition
    }
}

/// Asked by the AI when it could not make out a word that matters.
public struct Question: Sendable, Equatable {
    public var text: String
    public var options: [String]

    public init(text: String, options: [String]) {
        self.text = text
        self.options = options
    }
}

public struct RewriteResult: Sendable, Equatable {
    public var text: String
    public var question: Question?
    public var firstTokenSeconds = 0.0
    public var totalSeconds = 0.0
    public var stats = GenerationStats()

    public init(text: String, question: Question? = nil) {
        self.text = text
        self.question = question
    }

    /// Splits an answer, finished or still arriving, into the message and the question.
    public init(answer: String, mode: TargetMode) {
        var lines = answer.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let last = lines.last, last.hasPrefix("ASK:") {
            let parts = last.dropFirst(4).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if let text = parts.first { question = Question(text: text, options: Array(parts.dropFirst().prefix(3))) }
            lines.removeLast()
        } else if let last = lines.last, lines.count > 1, !last.isEmpty, "ASK:".hasPrefix(last) {
            // The beginning of the question, half a word so far.
            lines.removeLast()
        }
        text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if let prefix = mode.commandPrefix, !text.isEmpty, !text.hasPrefix(prefix) { text = prefix + text }
    }
}

/// Sends the speech with the rules and hands over what comes back.
public struct Rewriter: Sendable {
    private let model: any LanguageModel

    public init(model: any LanguageModel) { self.model = model }

    public func prepare() async { await model.prepare() }

    /// - Parameter progress: the message as it is being written.
    public func rewrite(_ request: RewriteRequest, progress: @Sendable (String) -> Void = { _ in }) async throws -> RewriteResult {
        let started = ContinuousClock.now
        var answer = "", firstToken: Double?, stats = GenerationStats()
        for try await event in model.stream(Prompt.messages(for: request), maxTokens: 1_000 + request.source.count + (request.addition.map { $0.message.count + $0.text.count } ?? 0)) {
            switch event {
            case .text(let piece):
                if firstToken == nil { firstToken = (ContinuousClock.now - started).seconds }
                answer += piece
                progress(RewriteResult(answer: answer, mode: request.mode).text)
            case .finished(let value):
                stats = value
            }
        }
        try Task.checkCancellation()
        var result = RewriteResult(answer: answer, mode: request.mode)
        guard !result.text.isEmpty else { throw LanguageModelError.emptyAnswer }
        result.totalSeconds = (ContinuousClock.now - started).seconds
        result.firstTokenSeconds = firstToken ?? result.totalSeconds
        result.stats = stats
        return result
    }
}

extension Duration {
    public var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
