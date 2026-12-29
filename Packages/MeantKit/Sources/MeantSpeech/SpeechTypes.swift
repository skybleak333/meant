import Foundation
import MeantCore

/// The transcript of one segment of speech.
public struct SpeechResult: Sendable, Equatable {
    public var text: String
    /// A two-letter language code, `ru` for example.
    public var language: String?
    public var processingSeconds: Double
    /// The same speech as another recognizer heard it.
    public var alternative: String?

    public init(text: String, language: String?, processingSeconds: Double) {
        self.text = text
        self.language = language
        self.processingSeconds = processingSeconds
    }
}

public struct SpeechOptions: Sendable, Equatable {
    /// A fixed language, or `nil` to detect it.
    public var language: String?
    /// The languages the detection chooses from. Empty means all supported ones.
    public var candidateLanguages: [String]
    /// Names and terms the speaker uses: a hint for the recognizer.
    public var vocabulary: [String]
    /// A quick preview for the screen.
    public var preview: Bool

    public init(language: String? = nil, candidateLanguages: [String] = [], vocabulary: [String] = [], preview: Bool = false) {
        self.language = language
        self.candidateLanguages = candidateLanguages
        self.vocabulary = vocabulary
        self.preview = preview
    }
}

public enum SpeechError: LocalizedError, Equatable {
    case modelMissing(String)
    case modelFailedToLoad
    case languageUnknown(String)
    case transcriptionFailed(Int32)
    case cancelled
    case nothingHeard
    case microphoneDenied
    case noInputDevice
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelMissing: String(localized: "The speech model isn’t downloaded yet. Open Settings → Language.")
        case .modelFailedToLoad: String(localized: "The speech model didn’t load. Download it again in Settings → Language.")
        case .languageUnknown(let code): String(localized: "Meant can’t transcribe this language yet: \(Locale.current.localizedString(forLanguageCode: code) ?? code)")
        case .transcriptionFailed: String(localized: "Couldn’t transcribe the speech. Try again.")
        case .cancelled: String(localized: "Cancelled")
        case .nothingHeard: String(localized: "No words heard. Check the microphone in Settings.")
        case .microphoneDenied: String(localized: "Meant can’t hear you. Allow the microphone in System Settings → Privacy & Security → Microphone.")
        case .noInputDevice: String(localized: "No microphone found. Connect one and try again.")
        case .captureFailed(let reason): String(localized: "Recording didn’t start: \(reason)")
        }
    }
}

public protocol SpeechEngine: Sendable {
    func load() async throws
    func unload() async
    func detectLanguage(_ samples: [Float], among candidates: [String]) async -> String?
    func transcribe(_ samples: [Float], options: SpeechOptions) async throws -> SpeechResult
    /// Interrupts the running transcription.
    func abort()
    /// Stops a running preview: the final transcription must not wait for it.
    func abortPreview()
}

public enum SpeechFormat {
    public static let sampleRate = 16_000
}

extension SpeechEngine {
    public func abortPreview() {}
}
