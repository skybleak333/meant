import Foundation
import MeantCore

/// Two recognizers for one speech.
///
/// GigaAM makes fewer mistakes but knows 21 languages and cannot tell which one it hears. TinyASR names the language, gives a second
/// opinion on it and does the other languages alone. They fail in different places ("raid limit" and "README" were both "rate limit"),
/// so the result carries both transcripts whole, and the AI decides by the meaning.
public actor RoutedEngine: SpeechEngine {
    private let main: (any SpeechEngine)?
    private let second: any SpeechEngine
    private let mainLanguages: Set<String>
    private let onlyLanguage: String?

    /// - Parameter main: `nil` while its model is not downloaded.
    public init(main: (any SpeechEngine)?, second: any SpeechEngine, mainLanguages: Set<String> = GigaAMEngine.languages,
                candidateLanguages: [String] = []) {
        self.main = main
        self.second = second
        self.mainLanguages = mainLanguages
        onlyLanguage = candidateLanguages.count == 1 ? candidateLanguages[0] : nil
    }

    /// The small model first: it names the language, and live text appears while the big one is still loading.
    public func load() async throws {
        try await second.load()
        try await main?.load()
    }

    public func unload() async {
        await main?.unload()
        await second.unload()
    }

    public nonisolated func abortPreview() {
        main?.abortPreview()
        second.abortPreview()
    }

    public nonisolated func abort() {
        main?.abort()
        second.abort()
    }

    public func detectLanguage(_ samples: [Float], among candidates: [String]) async -> String? {
        if let onlyLanguage { return onlyLanguage }
        try? await second.load()
        return await second.detectLanguage(samples, among: candidates)
    }

    public func transcribe(_ samples: [Float], options: SpeechOptions) async throws -> SpeechResult {
        let started = ContinuousClock.now
        var options = options
        if options.language == nil { options.language = await detectLanguage(samples, among: options.candidateLanguages) }
        guard let main, let language = options.language, mainLanguages.contains(language) else {
            return try await second.transcribe(samples, options: options)
        }
        if options.preview { return try await main.transcribe(samples, options: options) }

        // One works on the graphics chip, the other on the processor: together they take as long as the slower one.
        let fixed = options
        async let opinion = second.transcribe(samples, options: fixed)
        var result: SpeechResult
        do {
            result = try await main.transcribe(samples, options: fixed)
        } catch {
            if error as? SpeechError == .cancelled { throw error }
            return try await opinion
        }
        do {
            let other = try await opinion.text
            func words(_ text: String) -> Int { text.split(separator: " ").count }
            // A transcript that is much shorter has lost a piece of the speech: the fuller one leads.
            let (first, second) = words(result.text) * 4 < words(other) * 3 ? (other, result.text) : (result.text, other)
            result.text = first
            if !second.isEmpty, second != first { result.alternative = second }
        } catch SpeechError.cancelled {
            throw SpeechError.cancelled
        } catch {
            // The language pack is not here and cannot be downloaded: one transcript is enough.
        }
        result.language = language
        result.processingSeconds = (ContinuousClock.now - started).seconds
        return result
    }
}
