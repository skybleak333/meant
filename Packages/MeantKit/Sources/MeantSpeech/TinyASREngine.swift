import CTinyASR
import Foundation
import MeantCore

/// TinyASR, the recognizer of Telegram: a pack of 30–40 MB per group of languages, runs on the CPU in a fraction of a second.
///
/// It also tells languages apart (tinylid, inside the app). The packs come from outside: the engine asks for one by the language it needs.
public actor TinyASREngine: SpeechEngine {
    private nonisolated let queue = DispatchSerialQueue(label: "app.meant.tinyasr", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let own: [String]
    private let packFile: @Sendable (LanguagePack) async throws -> URL
    private nonisolated let abortFlag = AbortFlag()
    private nonisolated let previewAbortFlag = AbortFlag()
    private var detector: OpaquePointer?
    private var models: OpaquePointer?
    private var loadedPack: LanguagePack?

    /// - Parameters:
    ///   - own: the languages this person is likely to speak, the likeliest first: its pack is loaded ahead of time.
    ///   - packFile: where the pack is; downloads it first if it has to.
    public init(own: [String] = [], packFile: @escaping @Sendable (LanguagePack) async throws -> URL) {
        self.own = own.filter { LanguagePack.pack(for: $0) != nil }
        self.packFile = packFile
    }

    isolated deinit { unload() }

    public func load() async throws {
        if detector == nil {
            let bytes = try SpeechResources.unpacked("tinylid.bin")
            detector = bytes.withUnsafeBytes { tinylid_load($0.baseAddress, $0.count) }
            guard let detector else { throw SpeechError.modelFailedToLoad }
            tinylid_set_threads(detector, Self.threads)
        }
        if models == nil, let language = own.first { _ = try await model(for: language) }
    }

    public func unload() {
        tinyasr_free(models)
        tinylid_free(detector)
        (models, detector, loadedPack) = (nil, nil, nil)
    }

    public nonisolated func abort() {
        abortFlag.raise()
        previewAbortFlag.raise()
    }

    public nonisolated func abortPreview() { previewAbortFlag.raise() }

    public func detectLanguage(_ samples: [Float], among candidates: [String]) -> String? {
        guard let detector, !samples.isEmpty else { return nil }
        let known = candidates.filter { LanguagePack.pack(for: $0) != nil }
        if known.count == 1 { return known[0] }
        let languages = known.isEmpty ? LanguagePack.languages : known
        var heard = [Float](repeating: 0, count: Int(tinylid_num_languages(detector)))
        guard tinylid_predict_parallel(detector, samples, samples.count, UInt32(SpeechFormat.sampleRate), 0, &heard) == 0,
              tinylid_restrict(detector, heard, languages.map(Self.packCode).joined(separator: ","), &heard) == 0 else { return nil }
        let codes = Dictionary(uniqueKeysWithValues: heard.indices.map { (String(cString: tinylid_language(detector, UInt32($0))), heard[$0]) })
        return Self.likeliest(languages.map { ($0, codes[Self.packCode($0)] ?? 0) }, own: known.isEmpty ? own : [])
    }

    /// Close languages are easy to mix up: a short Russian phrase sounds Belarusian. A language the person is known to speak wins
    /// unless another one is ten times as likely (measured in docs/TESTING.md).
    static func likeliest(_ probabilities: [(language: String, value: Float)], own: [String]) -> String? {
        let weighted = probabilities.map { ($0.language, own.contains($0.language) ? $0.value * 10 : $0.value) }
        return weighted.max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil }
    }

    public func transcribe(_ samples: [Float], options: SpeechOptions) async throws -> SpeechResult {
        let abortFlag = options.preview ? previewAbortFlag : abortFlag
        abortFlag.lower()
        let started = ContinuousClock.now
        if detector == nil { try await load() }
        let language = options.language ?? detectLanguage(samples, among: options.candidateLanguages) ?? own.first ?? "en"
        let models = try await model(for: language)
        if abortFlag.isRaised { throw SpeechError.cancelled }
        if options.preview { try Task.checkCancellation() }

        var reason = [CChar](repeating: 0, count: 256)
        // A preview takes the likeliest word every time, the final text compares four versions.
        guard let file = tinyasr_file_new(models, Self.packCode(language), options.preview ? 1 : 4, &reason, reason.count) else {
            throw SpeechError.modelFailedToLoad
        }
        defer { tinyasr_file_free(file) }
        if !options.vocabulary.isEmpty { tinyasr_file_set_context(file, options.vocabulary.joined(separator: ", "), nil, nil, 0) }
        // Without a moment of silence at the start the first phrase gets lost now and then (measured in docs/TESTING.md).
        let silence = [Float](repeating: 0, count: SpeechFormat.sampleRate / 2)
        tinyasr_file_push(file, silence, silence.count)
        var text = ""
        for start in stride(from: 0, to: samples.count, by: SpeechFormat.sampleRate) {
            if abortFlag.isRaised { throw SpeechError.cancelled }
            let piece = samples[start..<min(samples.count, start + SpeechFormat.sampleRate)]
            piece.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
            Self.collect(from: file, into: &text)
        }
        tinyasr_file_finish(file)
        Self.collect(from: file, into: &text)
        if abortFlag.isRaised { throw SpeechError.cancelled }
        return SpeechResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines), language: language,
                            processingSeconds: (ContinuousClock.now - started).seconds)
    }

    private func model(for language: String) async throws -> OpaquePointer {
        guard let pack = LanguagePack.pack(for: language) else { throw SpeechError.languageUnknown(language) }
        if let models, loadedPack == pack { return models }
        let file = try await packFile(pack)
        // Another call may have loaded the same pack while this one waited for the file.
        if let models, loadedPack == pack { return models }
        let model = try Gzip.unpack(file), detector = try SpeechResources.unpacked("silero_vad.onnx")
        var reason = [CChar](repeating: 0, count: 256)
        let loaded = model.withUnsafeBytes { model in
            detector.withUnsafeBytes { tinyasr_load(model.baseAddress, model.count, $0.baseAddress, $0.count, &reason, reason.count) }
        }
        guard let loaded else { throw SpeechError.modelFailedToLoad }
        tinyasr_set_threads(loaded, Self.threads)
        tinyasr_free(models)
        (models, loadedPack) = (loaded, pack)
        return loaded
    }

    private struct Word: Decodable {
        var text: String
        /// Written without a space before it, as in Chinese.
        var join: Bool?
    }

    private static func collect(from file: OpaquePointer, into text: inout String) {
        while let json = tinyasr_file_next(file) {
            let words = (try? JSONDecoder().decode([Word].self, from: Data(bytes: json, count: strlen(json)))) ?? []
            for word in words { text += (word.join == true || text.isEmpty ? "" : " ") + word.text }
        }
    }

    /// The two kinds of Kurdish have codes of their own inside the pack.
    private static let packCodes = ["ku": "ku-Kurmanji", "ckb": "ku-Sorani"]
    private static func packCode(_ language: String) -> String { packCodes[language] ?? language }

    private static let threads: UInt32 = {
        var cores: Int32 = 0, size = MemoryLayout<Int32>.size
        // Steps wait for the slowest thread, so only the fast cores take part.
        return sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0 ? UInt32(min(4, max(2, cores))) : 2
    }()
}
