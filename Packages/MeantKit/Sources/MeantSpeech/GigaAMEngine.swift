import CTranscribe
import Foundation

/// GigaAM Multilingual v2 through transcribe.cpp: 21 languages with English words in them.
///
/// Sets punctuation itself, keeps slips of the tongue and needs 0.05 s for a phrase (measurements in docs/TESTING.md).
public actor GigaAMEngine: SpeechEngine {
    private nonisolated let queue = DispatchSerialQueue(label: "app.meant.gigaam", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public static let languages: Set<String> = [
        "ru", "en", "de", "fr", "es", "it", "pt", "nl", "pl", "ro", "be", "kk", "ky", "uz", "tg", "tk", "az", "ka", "hy", "ba", "tt",
    ]

    private let modelURL: URL
    private nonisolated let abortFlag = AbortFlag()
    private var session: OpaquePointer?

    public init(modelURL: URL) {
        self.modelURL = modelURL
        transcribe_log_set({ _, _, _ in }, nil)
    }

    isolated deinit {
        if let session { transcribe_close(session) }
    }

    public func load() throws {
        guard session == nil else { return }
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw SpeechError.modelMissing(modelURL.lastPathComponent)
        }
        _ = transcribe_init_backends_default()
        var modelParams = transcribe_model_load_params()
        transcribe_model_load_params_init(&modelParams)
        var sessionParams = transcribe_session_params()
        transcribe_session_params_init(&sessionParams)
        var opened: OpaquePointer?
        guard transcribe_open(modelURL.path, &modelParams, &sessionParams, &opened) == TRANSCRIBE_OK, let opened else {
            throw SpeechError.modelFailedToLoad
        }
        transcribe_set_abort_callback(opened, { pointer in
            guard let pointer else { return false }
            return Unmanaged<AbortFlag>.fromOpaque(pointer).takeUnretainedValue().isRaised
        }, Unmanaged.passUnretained(abortFlag).toOpaque())
        session = opened
        // The first run compiles the Metal pipelines: do it while the user is still speaking.
        _ = try? run([Float](repeating: 0, count: SpeechFormat.sampleRate), language: nil)
    }

    public func unload() {
        if let session { transcribe_close(session) }
        session = nil
    }

    public nonisolated func abort() { abortFlag.raise() }

    /// The model does not say which language it hears.
    public func detectLanguage(_ samples: [Float], among candidates: [String]) -> String? { nil }

    public func transcribe(_ samples: [Float], options: SpeechOptions) throws -> SpeechResult {
        try load()
        abortFlag.lower()
        let started = ContinuousClock.now
        // Speech that begins with the very first sample may lose its beginning, up to half of the phrase.
        var audio = [Float](repeating: 0, count: SpeechFormat.sampleRate / 2) + samples
        if samples.count < SpeechFormat.sampleRate / 2 {
            audio.append(contentsOf: repeatElement(0, count: SpeechFormat.sampleRate / 2 - samples.count))
        }
        let language = options.language.flatMap { Self.languages.contains($0) ? $0 : nil }
        let text = try run(audio, language: language)
        return SpeechResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines), language: language,
                            processingSeconds: (ContinuousClock.now - started).seconds)
    }

    private func run(_ audio: [Float], language: String?) throws -> String {
        guard let session else { throw SpeechError.modelFailedToLoad }
        var params = transcribe_run_params()
        transcribe_run_params_init(&params)
        let status = (language ?? "auto").withCString { code in
            params.language = language == nil ? nil : code
            return transcribe_run(session, audio, Int32(audio.count), &params)
        }
        if abortFlag.isRaised { throw SpeechError.cancelled }
        guard status == TRANSCRIBE_OK else { throw SpeechError.transcriptionFailed(Int32(bitPattern: status.rawValue)) }
        return transcribe_full_text(session).map { String(cString: $0) } ?? ""
    }
}
