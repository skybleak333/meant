import Foundation
import MeantCore

public struct Transcript: Sendable, Equatable {
    public var text: String
    public var language: String?
    public var audioSeconds: Double
    /// How long the user waited after the recording stopped.
    public var tailSeconds: Double
    /// Total running time of the model, including the work done while recording.
    public var processingSeconds: Double
    public var segments: Int
    /// One line per segment: its bounds in seconds, the share of speech and how many characters came back. No text.
    public var segmentLog: [String] = []
    /// The same speech as another recognizer heard it, if it heard something else.
    public var alternative: String?

    public init(text: String, language: String?, audioSeconds: Double, tailSeconds: Double,
                processingSeconds: Double, segments: Int) {
        self.text = text
        self.language = language
        self.audioSeconds = audioSeconds
        self.tailSeconds = tailSeconds
        self.processingSeconds = processingSeconds
        self.segments = segments
    }
}

/// The text on the screen during a dictation: the confirmed part and the tail that may still change.
public struct LiveText: Sendable, Equatable {
    public var confirmed: String
    public var tentative: String

    public init(confirmed: String = "", tentative: String = "") {
        self.confirmed = confirmed
        self.tentative = tentative
    }

    public var isEmpty: Bool { confirmed.isEmpty && tentative.isEmpty }
}

public struct DictationOptions: Sendable {
    public var language: String?
    public var candidateLanguages: [String]
    public var vocabulary: [String]
    /// Show the text as it is spoken.
    public var livePreview: Bool
    /// The language of the preview until the language of the speech is known: usually that of the previous dictation.
    /// On two seconds of sound the detection makes mistakes and writes Russian speech in English.
    public var previewLanguage: String?

    public init(language: String? = nil, candidateLanguages: [String] = [], vocabulary: [String] = [], livePreview: Bool = true,
                previewLanguage: String? = nil) {
        self.language = language
        self.candidateLanguages = candidateLanguages
        self.vocabulary = vocabulary
        self.livePreview = livePreview
        self.previewLanguage = previewLanguage
    }
}

/// One dictation: takes in sound, cuts it at pauses and transcribes the segments while still recording,
/// so that only the tail is left to process after the stop.
public actor DictationSession {
    private let engine: any SpeechEngine
    private let options: DictationOptions
    private var detector: any VoiceActivityDetecting
    private var segmenter = PauseSegmenter()

    private var samples: [Float] = []
    /// How many samples from the start of the recording have been dropped already.
    private var discarded = 0
    private var analysed = 0
    private var totalSamples = 0

    private var texts: [String] = []
    /// The second opinion on each of the `texts`.
    private var alternatives: [String?] = []
    private var processing = 0.0
    private var lockedLanguage: String?
    /// An energy detector next to Silero: it still notices quiet speech that Silero misses.
    private var energy = EnergyVAD()
    /// Gain for the speech detector: a quiet microphone must not look like silence. The recognizers get the original sound.
    private var gain = AutomaticGain()
    /// Loudness of the VAD frames, to tell real silence from quiet speech.
    private var frameLevels: [Float] = []
    /// Frames where Silero hears speech, not just the energy detector.
    private var voiced: [Bool] = []
    /// Loudness of the loudest real speech in this dictation.
    private var speechLevel: Float = 0
    private var chain: Task<Void, any Error>?
    private var segmentCount = 0
    private var segmentLog: [String] = []
    private var failure: (any Error)?
    private var firstLanguage: String?

    private nonisolated let liveContinuation: AsyncStream<LiveText>.Continuation
    /// The text as it is spoken: confirmed segments and a quick preview of the unfinished one.
    public nonisolated let live: AsyncStream<LiveText>
    private var tentative = ""
    private var previewTask: Task<Void, Never>?
    /// Grows with every new segment: the preview of the old one is no longer needed.
    private var previewGeneration = 0
    private var lastPreviewSample = 0
    private var previewSeconds = 0.3
    /// The language detected in the first seconds: switches the preview if today's language is not yesterday's.
    private var probedLanguage: String?
    private var probed = false
    private var pendingFinals = 0
    private var previewEnabled: Bool
    private var previewedSpeech = 0

    /// Final transcription of the current segment, started in a pause: most dictations end right there, and the answer is ready
    /// before the key is pressed. If more words follow, it is thrown away.
    private struct Early {
        var start: Int
        var speechFrames: Int
        var task: Task<SpeechResult, any Error>
    }
    private var early: Early?
    static let earlyPause = 0.4

    public init(engine: any SpeechEngine, detector: sending any VoiceActivityDetecting, options: DictationOptions) {
        self.engine = engine
        self.detector = detector
        self.options = options
        self.lockedLanguage = options.language
        previewEnabled = options.livePreview
        (live, liveContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public func ingest(_ chunk: [Float]) {
        samples.append(contentsOf: chunk)
        totalSamples += chunk.count
        analyse()
    }

    /// Waits for all segments and returns the final text.
    public func finish() async throws -> Transcript {
        let started = ContinuousClock.now
        previewEnabled = false
        dropPreview()
        await previewTask?.value
        defer { liveContinuation.finish() }

        // Fills up the last VAD window with silence, so that the end of the last word is not lost.
        let remainder = totalSamples - analysed
        if remainder > 0 {
            let padding = VoiceActivityFrame.size - remainder % VoiceActivityFrame.size
            samples.append(contentsOf: repeatElement(0, count: padding % VoiceActivityFrame.size))
            totalSamples += padding % VoiceActivityFrame.size
            analyse()
        }
        if let tail = segmenter.finish() { enqueue(tail) }
        guard let chain else { throw SpeechError.nothingHeard }
        try await chain.value

        let text = Self.join(texts)
        guard !text.isEmpty else { throw failure ?? SpeechError.nothingHeard }
        var transcript = Transcript(
            text: text,
            language: lockedLanguage ?? firstLanguage,
            audioSeconds: Double(totalSamples) / Double(SpeechFormat.sampleRate),
            tailSeconds: (ContinuousClock.now - started).seconds,
            processingSeconds: processing,
            segments: segmentCount
        )
        transcript.segmentLog = segmentLog
        transcript.alternative = joined(texts, alternatives)
        liveContinuation.yield(LiveText(confirmed: text))
        return transcript
    }

    public func cancel() {
        previewEnabled = false
        previewTask?.cancel()
        chain?.cancel()
        early?.task.cancel()
        engine.abort()
        liveContinuation.finish()
    }

    // MARK: - Cutting

    private func analyse() {
        let available = (totalSamples - analysed) / VoiceActivityFrame.size * VoiceActivityFrame.size
        guard available > 0 else { return }
        let start = analysed - discarded
        let window = Array(samples[start..<start + available])
        analysed += available

        let boosted = gain.apply(window)
        var probabilities = detector.probabilities(for: boosted)
        let expected = available / VoiceActivityFrame.size
        // The detector must return a value per window; a missing one counts as speech, so that nothing is thrown away.
        if probabilities.count < expected {
            probabilities += repeatElement(1, count: expected - probabilities.count)
        }
        let energetic = energy.probabilities(for: window)
        var combined: [Float] = []
        for index in 0..<expected {
            let silero = probabilities[index]
            let loud = index < energetic.count ? energetic[index] : 0
            combined.append(max(silero, loud))
            voiced.append(silero >= 0.5)
            let frame = window[(index * VoiceActivityFrame.size)..<((index + 1) * VoiceActivityFrame.size)]
            frameLevels.append(AutomaticGain.rms(frame))
        }
        for cut in segmenter.append(combined) { enqueue(cut) }
        startEarly()
        schedulePreview()
        discardConsumedSilence()
    }

    private func enqueue(_ cut: PauseSegmenter.Cut) {
        let seconds = { (frame: Int) in String(format: "%.1f", Double(frame) * VoiceActivityFrame.seconds) }
        let info = "\(seconds(cut.frames.lowerBound))–\(seconds(cut.frames.upperBound))s speech=\(seconds(cut.speechFrames))s"
        // Skip only real silence: almost no speech and a loudness below −55 dB.
        // Quiet speech the detector is unsure about is still transcribed.
        let levels = frameLevels[max(0, min(cut.frames.lowerBound, frameLevels.count))..<min(cut.frames.upperBound, frameLevels.count)]
        let loudest = levels.max() ?? 0
        let silent = loudest < AutomaticGain.silenceLevel
        guard !(Double(cut.speechFrames) * VoiceActivityFrame.seconds < 0.1 && silent) else {
            segmentLog.append(info + " skipped-silence")
            return
        }
        // A rustle after the speech: Silero hears no voice, and the sound is 15 dB quieter than what was said. The model makes up
        // words for it. A quiet speaker is safe: the comparison is with their own voice.
        let range = max(0, min(cut.frames.lowerBound, voiced.count))..<min(cut.frames.upperBound, voiced.count)
        let voicedSeconds = Double(voiced[range].count { $0 }) * VoiceActivityFrame.seconds
        guard voicedSeconds >= 0.2 || speechLevel == 0 || loudest >= speechLevel * 0.18 else {
            segmentLog.append(info + " skipped-noise")
            return
        }
        if voicedSeconds >= 0.5 { speechLevel = max(speechLevel, loudest) }
        let audio = slice(frames: cut.frames)
        let ready = early.flatMap { $0.start == cut.frames.lowerBound && $0.speechFrames == cut.speechFrames ? $0.task : nil }
        early = nil
        segmentCount += 1
        pendingFinals += 1
        previewGeneration += 1
        let previous = chain
        chain = Task { [weak self] in
            try await previous?.value
            try Task.checkCancellation()
            try await self?.transcribe(audio, ready: ready, info: info + String(format: " samples=%.1fs", Double(audio.count) / 16_000))
        }
    }

    /// Starts the final transcription as soon as the speaker pauses.
    private func startEarly() {
        guard previewEnabled, pendingFinals == 0, Double(segmenter.trailingSilence) * VoiceActivityFrame.seconds >= Self.earlyPause,
              Double(segmenter.pendingSpeechFrames) * VoiceActivityFrame.seconds >= 0.4 else { return }
        let start = segmenter.pendingStart, speech = segmenter.pendingSpeechFrames
        guard early?.start != start || early?.speechFrames != speech else { return }
        early?.task.cancel()
        let end = segmenter.frameCount - segmenter.trailingSilence + Int(0.3 / VoiceActivityFrame.seconds)
        let audio = slice(frames: start..<min(end, segmenter.frameCount))
        let options = finalOptions
        dropPreview()
        let task = Task { [engine] in
            try Task.checkCancellation()
            return try await engine.transcribe(audio, options: options)
        }
        early = Early(start: start, speechFrames: speech, task: task)
        Task { [weak self] in
            guard let result = try? await task.value else { return }
            await self?.earlyFinished(result, start: start, speechFrames: speech)
        }
    }

    private func earlyFinished(_ result: SpeechResult, start: Int, speechFrames: Int) {
        guard early?.start == start, early?.speechFrames == speechFrames, segmenter.pendingSpeechFrames == speechFrames else { return }
        // The best text so far: show it instead of the rougher preview.
        guard previewEnabled, !result.text.isEmpty else { return }
        tentative = result.text
        liveContinuation.yield(LiveText(confirmed: Self.join(texts), tentative: tentative))
    }

    private static func join(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The whole second transcript. Where there is no second opinion, the first one stands.
    private func joined(_ texts: [String], _ alternatives: [String?]) -> String? {
        guard alternatives.contains(where: { $0 != nil }) else { return nil }
        return Self.join(zip(texts, alternatives).map { $1 ?? $0 })
    }

    private var finalOptions: SpeechOptions {
        // The probe of the first seconds agrees with the language of the previous dictation: two independent signs, no third check.
        let agreed = probedLanguage != nil && probedLanguage == options.previewLanguage ? probedLanguage : nil
        return SpeechOptions(
            language: lockedLanguage ?? agreed,
            candidateLanguages: options.candidateLanguages,
            vocabulary: options.vocabulary
        )
    }

    private func transcribe(_ audio: [Float], ready: Task<SpeechResult, any Error>?, info: String) async throws {
        let result: SpeechResult
        do {
            // A failed early attempt is no reason to lose the words: transcribe again.
            if let done = try? await ready?.value {
                result = done
            } else {
                result = try await engine.transcribe(audio, options: finalOptions)
            }
        } catch {
            pendingFinals -= 1
            if error is CancellationError || error as? SpeechError == .cancelled { throw error }
            // One failed segment must not cost the whole dictation: keep the others and write the reason to the log.
            segmentLog.append(info + " failed: \(error)")
            failure = error
            return
        }
        pendingFinals -= 1
        processing += result.processingSeconds
        // The language is fixed by the first segment longer than 4 seconds: a short probe is wrong more often.
        if lockedLanguage == nil, audio.count >= SpeechFormat.sampleRate * 4 { lockedLanguage = result.language }
        segmentLog.append(info + (ready == nil ? "" : " early") + " chars=\(result.text.count) lang=\(result.language ?? "-")")
        guard !result.text.isEmpty else { return }
        if firstLanguage == nil { firstLanguage = result.language }
        texts.append(result.text)
        alternatives.append(result.alternative)
        // The preview of this segment is confirmed now; the next one shows what was said after it.
        if pendingFinals == 0 { tentative = "" }
        liveContinuation.yield(LiveText(confirmed: Self.join(texts), tentative: tentative))
    }

    // MARK: - Draft for the screen

    /// A quick preview of the unfinished segment, so that users see their words at once.
    /// It does not get in the way of the final transcription: it starts only when that one is idle.
    private func schedulePreview() {
        // Nothing new was said since the last draft: leave the model to the final transcription.
        guard previewEnabled, previewTask == nil, pendingFinals == 0, segmenter.totalSpeechFrames > previewedSpeech else { return }
        guard Double(segmenter.pendingSpeechFrames) * VoiceActivityFrame.seconds >= 0.4 else { return }
        // Silence after speech: a rustle is not shown, or the model "hears" words in it.
        let voicedNow = Double(voiced[min(segmenter.pendingStart, voiced.count)...].count { $0 }) * VoiceActivityFrame.seconds
        guard voicedNow >= 0.2 || speechLevel == 0 else { return }
        // A fast model updates the text more often, a slow one does not spend all its time on previews.
        let interval = min(0.6, max(0.3, previewSeconds * 2))
        guard Double(totalSamples - lastPreviewSample) >= interval * Double(SpeechFormat.sampleRate) else { return }
        lastPreviewSample = totalSamples
        previewedSpeech = segmenter.totalSpeechFrames
        let audio = slice(frames: segmenter.pendingStart..<segmenter.frameCount)
        guard audio.count >= SpeechFormat.sampleRate / 2 else { return }
        let generation = previewGeneration
        let probe = !probed && lockedLanguage == nil && Double(audio.count) >= 3 * Double(SpeechFormat.sampleRate)
        if probe { probed = true }
        let candidates = options.candidateLanguages
        let previewOptions = SpeechOptions(
            language: lockedLanguage ?? probedLanguage ?? options.previewLanguage,
            candidateLanguages: options.candidateLanguages,
            vocabulary: options.vocabulary,
            preview: true
        )
        let engine = engine
        // Apart from the preview: the text on the screen must not wait for it.
        if probe {
            Task { [weak self] in
                if let language = await engine.detectLanguage(audio, among: candidates) { await self?.remember(language) }
            }
        }
        previewTask = Task { [weak self] in
            let result = try? await engine.transcribe(audio, options: previewOptions)
            await self?.previewFinished(result, generation: generation)
        }
    }

    /// The final transcription is about to start: a rough preview only keeps the model busy.
    private func dropPreview() {
        previewTask?.cancel()
        engine.abortPreview()
    }

    private func remember(_ language: String) { probedLanguage = language }

    private func previewFinished(_ result: SpeechResult?, generation: Int) {
        previewTask = nil
        if let result { previewSeconds = result.processingSeconds }
        guard previewEnabled, generation == previewGeneration, let text = result?.text else { return }
        // The last words of a cut sound come and go. An empty preview must not wipe out what is already on the screen.
        guard !text.isEmpty else { return }
        tentative = text
        liveContinuation.yield(LiveText(confirmed: Self.join(texts), tentative: tentative))
    }

    private func slice(frames: Range<Int>) -> [Float] {
        let lower = max(0, frames.lowerBound * VoiceActivityFrame.size - discarded)
        let upper = min(samples.count, frames.upperBound * VoiceActivityFrame.size - discarded)
        return lower < upper ? Array(samples[lower..<upper]) : []
    }

    /// Frees the sound that has gone to transcription: a long dictation must not fill the memory.
    private func discardConsumedSilence() {
        let consumed = segmenter.pendingStart * VoiceActivityFrame.size - discarded
        guard consumed > SpeechFormat.sampleRate * 5 else { return }
        samples.removeFirst(consumed)
        discarded += consumed
    }
}
