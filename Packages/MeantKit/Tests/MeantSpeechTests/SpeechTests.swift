import Foundation
import Testing
@testable import MeantSpeech

@Suite("Cutting at pauses")
struct PauseSegmenterTests {
    /// VAD frames of 32 ms: `speech` seconds of speech, then `pause` seconds of silence.
    func frames(speech: Double, pause: Double) -> [Float] {
        Array(repeating: 0.9, count: Int(speech / VoiceActivityFrame.seconds))
            + Array(repeating: 0.05, count: Int(pause / VoiceActivityFrame.seconds))
    }

    @Test func shortPauseInShortSegmentDoesNotCut() {
        var segmenter = PauseSegmenter()
        #expect(segmenter.append(frames(speech: 5, pause: 0.5)).isEmpty)
    }

    @Test func longEnoughSegmentCutsInsidePause() throws {
        var segmenter = PauseSegmenter()
        let cuts = segmenter.append(frames(speech: 11, pause: 0.8))
        let cut = try #require(cuts.first)
        let seconds = Double(cut.frames.count) * VoiceActivityFrame.seconds
        #expect(seconds > 11 && seconds < 11.8, "режем посередине паузы, хвост слова цел")
    }

    @Test func nonStopSpeechIsCutBeforeTheWindowEnds() throws {
        var segmenter = PauseSegmenter()
        let cuts = segmenter.append(frames(speech: 40, pause: 0))
        let first = try #require(cuts.first)
        #expect(Double(first.frames.count) * VoiceActivityFrame.seconds <= 27.1, "кусок короче окна Whisper в 30 с")
    }

    @Test func leadingSilenceIsSkippedAndTailIsReturned() throws {
        var segmenter = PauseSegmenter()
        _ = segmenter.append(Array(repeating: 0.01, count: 300) + frames(speech: 3, pause: 0.2))
        let finished = segmenter.finish()
        let tail = try #require(finished)
        #expect(tail.frames.lowerBound > 250)
    }

    @Test func silenceOnlyGivesNothing() {
        var segmenter = PauseSegmenter()
        _ = segmenter.append(Array(repeating: 0.01, count: 500))
        let finished = segmenter.finish()
        #expect(finished == nil)
    }
}

@Suite("Which language is spoken")
struct LanguageChoiceTests {
    @Test func closeLanguageDoesNotReplaceTheOwnOne() {
        let heard: [(language: String, value: Float)] = [("be", 0.71), ("ru", 0.10), ("pl", 0.05)]
        #expect(TinyASREngine.likeliest(heard, own: ["ru", "en"]) == "ru")
        #expect(TinyASREngine.likeliest(heard, own: []) == "be")
    }

    @Test func clearlyForeignSpeechStaysForeign() {
        #expect(TinyASREngine.likeliest([("de", 0.97), ("en", 0.02), ("ru", 0.001)], own: ["ru", "en"]) == "de")
        #expect(TinyASREngine.likeliest([("de", 0), ("en", 0)], own: ["en"]) == nil)
    }

    @Test func everyLanguageHasOnePack() {
        #expect(Set(LanguagePack.languages).count == LanguagePack.languages.count)
        #expect(LanguagePack.pack(for: "uk")?.id == "en-ru-uk")
        #expect(LanguagePack.pack(for: "tlh") == nil)
        #expect(GigaAMEngine.languages.isSubset(of: LanguagePack.languages), "the second opinion must exist for every language of GigaAM")
    }
}

@Suite("The models inside the app")
struct SpeechResourcesTests {
    @Test func unpackIntoWorkingModels() throws {
        #expect(try SpeechResources.unpacked("tinylid.bin").count > 4_000_000)
        #expect(try SpeechResources.unpacked("silero_vad.onnx").count > 2_000_000)
        #expect(throws: (any Error).self) { try SpeechResources.unpacked("nothing") }
    }

    @Test func sileroTellsSpeechFromSilence() async throws {
        let detector = try #require(SileroVAD())
        let quiet = detector.probabilities(for: [Float](repeating: 0, count: 16_000))
        #expect(quiet.count == 16_000 / VoiceActivityFrame.size)
        #expect(quiet.allSatisfy { $0 < 0.3 })
        detector.reset()
        let speech = detector.probabilities(for: try Speech.say("Fix the typo in the header.", voice: "Samantha"))
        #expect(speech.count { $0 > 0.5 } > 20)
    }

    @Test func gzipWithNameInTheHeaderIsUnpacked() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "meant-gzip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "words.txt")
        try Data("one two three".utf8).write(to: file)
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = [file.path]
        try gzip.run()
        gzip.waitUntilExit()
        #expect(try Gzip.unpack(file.appendingPathExtension("gz")) == Data("one two three".utf8))
    }
}

@Suite("The recording log")
struct RecordingJournalTests {
    @Test func survivesRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "meant-journal-\(UUID().uuidString).pcm")
        let journal = try RecordingJournal(url: url)
        journal.append([0, 0.5, -0.5, 1])
        journal.close()
        let samples = try RecordingJournal.read(url)
        #expect(samples.count == 4)
        #expect(abs(samples[1] - 0.5) < 0.001)
        journal.discard()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

/// Checks with the real models: run only if they have been downloaded.
enum LocalModels {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MEANT_MODELS"] ?? NSHomeDirectory() + "/Library/Application Support/Meant/Models")
    static let giga = folder.appending(path: "gigaam-multilingual-v2-e2e-rnnt-Q4_K_M.gguf")
    static let pack = folder.appending(path: LanguagePack.pack(for: "ru")!.fileName)
    static var gigaExists: Bool { FileManager.default.fileExists(atPath: giga.path) }
    static var packExists: Bool { FileManager.default.fileExists(atPath: pack.path) }
}

enum Speech {
    /// The text read by a macOS voice.
    static func say(_ text: String, voice: String, rate: Int = 175) throws -> [Float] {
        let audio = FileManager.default.temporaryDirectory.appending(path: "meant-test-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: audio) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-r", String(rate), "-o", audio.path, text]
        try say.run()
        say.waitUntilExit()
        return try AudioFile.load(audio)
    }
}

@Suite("TinyASR on synthesized speech", .enabled(if: LocalModels.packExists))
struct TinyASRIntegration {
    private func engine() -> TinyASREngine { TinyASREngine(own: ["ru", "en"]) { LocalModels.folder.appending(path: $0.fileName) } }

    @Test func transcribesRussianThroughSession() async throws {
        let samples = try Speech.say("Поправь опечатку в заголовке на главной странице.", voice: "Milena")
        let session = DictationSession(engine: engine(), detector: try #require(SileroVAD()), options: DictationOptions())
        for start in stride(from: 0, to: samples.count, by: 1_600) {
            await session.ingest(Array(samples[start..<min(samples.count, start + 1_600)]))
        }
        let transcript = try await session.finish()
        #expect(transcript.language == "ru")
        #expect(transcript.text.lowercased().contains("опечатк"))
        #expect(transcript.text.lowercased().contains("заголов"))
    }

    @Test func detectsEnglishByItself() async throws {
        let result = try await engine().transcribe(try Speech.say("Fix the typo in the header, please.", voice: "Samantha"), options: SpeechOptions())
        #expect(result.language == "en")
        #expect(result.text.lowercased().contains("typo"))
    }

    @Test func missingPackIsAnError() async throws {
        let engine = TinyASREngine { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: URLError.self) { try await engine.transcribe([Float](repeating: 0.1, count: 16_000), options: SpeechOptions(language: "ja")) }
        await #expect(throws: SpeechError.languageUnknown("tlh")) { try await engine.transcribe([Float](repeating: 0.1, count: 16_000), options: SpeechOptions(language: "tlh")) }
    }

    @Test func silenceIsNothingHeard() async throws {
        let session = DictationSession(engine: engine(), detector: EnergyVAD(), options: DictationOptions())
        await session.ingest(Array(repeating: 0, count: 16_000 * 2))
        await #expect(throws: SpeechError.nothingHeard) { try await session.finish() }
    }
}

/// A stub engine: answers with its own name and records who was called.
private actor StubEngine: SpeechEngine {
    let name: String
    let detected: String?
    let fails: Bool
    private(set) var calls: [String?] = []

    init(_ name: String, detected: String? = nil, fails: Bool = false) {
        (self.name, self.detected, self.fails) = (name, detected, fails)
    }

    func load() {}
    func unload() {}
    func detectLanguage(_ samples: [Float], among candidates: [String]) -> String? { detected }
    func transcribe(_ samples: [Float], options: SpeechOptions) throws -> SpeechResult {
        calls.append(options.language)
        if fails { throw SpeechError.modelFailedToLoad }
        return SpeechResult(text: name, language: options.language, processingSeconds: 0.01)
    }
    nonisolated func abort() {}
}

@Suite("Choosing the model by language")
struct RoutingTests {
    let audio = [Float](repeating: 0.1, count: 16_000)

    @Test(arguments: [("ru", "giga"), ("de", "giga"), ("uk", "tiny"), ("ja", "tiny")])
    func detectedLanguageChoosesEngine(_ language: String, _ expected: String) async throws {
        let engine = RoutedEngine(main: StubEngine("giga"), second: StubEngine("tiny", detected: language))
        let result = try await engine.transcribe(audio, options: SpeechOptions())
        #expect(result.text == expected)
        #expect(result.language == language)
    }

    @Test func theOnlySpokenLanguageIsNotGuessed() async throws {
        // The detector "hears" English, but the settings say that the user speaks only Russian.
        let engine = RoutedEngine(main: StubEngine("giga"), second: StubEngine("tiny", detected: "en"), candidateLanguages: ["ru"])
        #expect(try await engine.transcribe(audio, options: SpeechOptions()).language == "ru")
    }

    @Test func speechIsCheckedByBothModels() async throws {
        let engine = RoutedEngine(main: StubEngine("Да, не трогай докер, они работают."),
                                  second: StubEngine("да не трогай вебхуки и докер они работают", detected: "ru"))
        let result = try await engine.transcribe(audio, options: SpeechOptions())
        #expect(result.text == "Да, не трогай докер, они работают.")
        #expect(result.alternative == "да не трогай вебхуки и докер они работают")
    }

    @Test func lostBeginningComesFromTheOtherModel() async throws {
        let engine = RoutedEngine(main: StubEngine("Добавь повтор с задержкой."), second: StubEngine("парсер цен отваливается по таймауту добавь повтор с задержкой", detected: "ru"))
        let result = try await engine.transcribe(audio, options: SpeechOptions())
        #expect(result.text.hasPrefix("парсер цен"))
        #expect(result.alternative == "Добавь повтор с задержкой.")
    }

    @Test func oneModelIsEnough() async throws {
        let small = RoutedEngine(main: nil, second: StubEngine("tiny", detected: "ru"))
        #expect(try await small.transcribe(audio, options: SpeechOptions()).text == "tiny")
        let broken = RoutedEngine(main: StubEngine("giga", fails: true), second: StubEngine("tiny", detected: "ru"))
        #expect(try await broken.transcribe(audio, options: SpeechOptions()).text == "tiny")
        let offline = RoutedEngine(main: StubEngine("giga"), second: StubEngine("tiny", detected: "ru", fails: true))
        #expect(try await offline.transcribe(audio, options: SpeechOptions()).text == "giga")
    }

    @Test func previewUsesOneModel() async throws {
        let engine = RoutedEngine(main: StubEngine("giga"), second: StubEngine("tiny", detected: "uk"))
        #expect(try await engine.transcribe(audio, options: SpeechOptions(preview: true)).text == "tiny")
        #expect(try await engine.transcribe(audio, options: SpeechOptions(language: "ru", preview: true)).text == "giga")
    }
}

@Suite("GigaAM on synthesized speech", .enabled(if: LocalModels.gigaExists))
struct GigaAMIntegration {
    @Test func transcribesRussianWithPunctuation() async throws {
        let engine = GigaAMEngine(modelURL: LocalModels.giga)
        let result = try await engine.transcribe(try Speech.say("Поправь опечатку в заголовке. Экран профиля не трогай.", voice: "Milena"),
                                                 options: SpeechOptions(language: "ru"))
        // The Metal context must be freed before the process ends, otherwise ggml crashes in its destructor.
        await engine.unload()
        #expect(result.text.lowercased().contains("опечатк"))
        #expect(result.text.contains("не трогай"))
        #expect(result.text.contains("."))
    }

    /// Without silence in front of it the model returned only "Добавь ретраи с задержкой…".
    @Test func speechFromTheFirstSampleKeepsItsBeginning() async throws {
        let engine = GigaAMEngine(modelURL: LocalModels.giga)
        let speech = try Speech.say("парсер цен отваливается по таймауту, добавь ретраи с задержкой и логируй каждую неудачную попытку", voice: "Milena", rate: 185)
        let result = try await engine.transcribe(speech + [Float](repeating: 0, count: 4_800), options: SpeechOptions(language: "ru"))
        await engine.unload()
        #expect(result.text.lowercased().hasPrefix("парсер цен"))
    }
}

/// A stub for Silero: there is a voice only where it is loud.
private struct LoudIsVoice: VoiceActivityDetecting {
    mutating func reset() {}
    mutating func probabilities(for samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: VoiceActivityFrame.size).map { start in
            AutomaticGain.rms(samples[start..<min(samples.count, start + VoiceActivityFrame.size)]) > 0.05 ? 1 : 0
        }
    }
}

@Suite("Noise after speech")
struct TrailingNoiseTests {
    private func tone(_ seconds: Double, _ level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * sin(Float($0) * 0.2) }
    }

    @Test func rustleAfterSpeechIsNotTranscribed() async throws {
        let engine = StubEngine("слово", detected: "ru")
        let session = DictationSession(engine: engine, detector: LoudIsVoice(), options: DictationOptions(language: "ru", livePreview: false))
        await session.ingest(tone(3, 0.4) + tone(4, 0.0001) + tone(1.5, 0.01) + tone(4, 0.0001))
        let transcript = try await session.finish()
        #expect(await engine.calls.count == 1, "шорох на 30 дБ тише речи не идёт в распознавание: \(transcript.segmentLog)")
    }

    @Test func quietSpeakerIsStillHeard() async throws {
        let engine = StubEngine("слово", detected: "ru")
        let session = DictationSession(engine: engine, detector: LoudIsVoice(), options: DictationOptions(language: "ru", livePreview: false))
        await session.ingest(tone(3, 0.02) + tone(4, 0.0001) + tone(3, 0.02) + tone(4, 0.0001))
        _ = try await session.finish()
        #expect(await engine.calls.count >= 1)
    }
}

/// Fails on the first segment and transcribes the others.
private actor FlakyEngine: SpeechEngine {
    private var count = 0
    func load() {}
    func unload() {}
    func detectLanguage(_ samples: [Float], among candidates: [String]) -> String? { "ru" }
    func transcribe(_ samples: [Float], options: SpeechOptions) throws -> SpeechResult {
        count += 1
        if count == 1 { throw SpeechError.transcriptionFailed(7) }
        return SpeechResult(text: "кусок \(count)", language: "ru", processingSeconds: 0.01)
    }
    nonisolated func abort() {}
}

@Suite("Failure of one segment")
struct SegmentFailureTests {
    @Test func otherSegmentsSurvive() async throws {
        let speech = (0..<16_000 * 12).map { 0.3 * sin(Float($0) * 0.2) }
        let pause = [Float](repeating: 0, count: 16_000 * 2)
        let session = DictationSession(engine: FlakyEngine(), detector: LoudIsVoice(), options: DictationOptions(language: "ru", livePreview: false))
        await session.ingest(speech + pause + speech + pause)
        let transcript = try await session.finish()
        #expect(transcript.text.contains("кусок 2"))
        #expect(transcript.segmentLog.contains { $0.contains("failed") })
    }
}

/// Counts the calls and answers with their number, so that a test sees which transcription was used.
private actor CountingEngine: SpeechEngine {
    private(set) var finals = 0
    func load() {}
    func unload() {}
    func detectLanguage(_ samples: [Float], among candidates: [String]) -> String? { "en" }
    func transcribe(_ samples: [Float], options: SpeechOptions) -> SpeechResult {
        if options.preview { return SpeechResult(text: "draft", language: "en", processingSeconds: 0) }
        finals += 1
        return SpeechResult(text: "Answer number \(finals).", language: "en", processingSeconds: 0)
    }
    nonisolated func abort() {}
}

@Suite("Work done during a pause")
struct EarlyTranscriptionTests {
    private func tone(_ seconds: Double) -> [Float] { (0..<Int(seconds * 16_000)).map { 0.2 * sin(Float($0) * 0.1) } }
    private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * 16_000)) }

    private func feed(_ session: DictationSession, _ audio: [Float]) async {
        for start in stride(from: 0, to: audio.count, by: 1_600) { await session.ingest(Array(audio[start..<min(audio.count, start + 1_600)])) }
    }

    @Test func pauseBeforeTheEndIsNotTranscribedTwice() async throws {
        let engine = CountingEngine()
        let session = DictationSession(engine: engine, detector: LoudIsVoice(), options: DictationOptions())
        await feed(session, tone(2) + silence(0.6))
        #expect(await firstText(of: session) == "Answer number 1.")
        #expect(try await session.finish().text == "Answer number 1.")
        #expect(await engine.finals == 1)
    }

    /// Live text shows the segment as soon as it is ready, instead of the quick draft.
    private func firstText(of session: DictationSession) async -> String? {
        for await live in session.live where live.tentative != "" && live.tentative != "draft" { return live.tentative }
        return nil
    }

    @Test func speechAfterThePauseIsNotLost() async throws {
        let engine = CountingEngine()
        let session = DictationSession(engine: engine, detector: LoudIsVoice(), options: DictationOptions())
        await feed(session, tone(2) + silence(0.6))
        #expect(await firstText(of: session) == "Answer number 1.")
        await feed(session, tone(1))
        // The segment now holds more speech, so it is transcribed again as a whole.
        #expect(try await session.finish().text == "Answer number 2.")
    }
}
