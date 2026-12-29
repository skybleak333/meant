import AppKit
import MeantCore
import MeantSpeech
import Observation

enum Stage: Equatable {
    case transcribing, composing

    var title: String {
        switch self {
        case .transcribing: String(localized: "Transcribing")
        case .composing: String(localized: "Writing the task")
        }
    }
}

enum Phase: Equatable {
    case idle
    case listening
    case processing(Stage)
    /// The task is ready and waits in the panel: edit it or insert it.
    case review
    case finished(String)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .listening, .processing: true
        default: false
        }
    }
}

/// The result of one dictation or of a rewritten selection: everything the review needs.
struct WorkResult: Equatable, Identifiable {
    var id = UUID()
    var source: String
    var sourceKind: RewriteRequest.Kind
    var transcript: Transcript?
    var rewrite: RewriteResult?
    var mode: TargetMode
    var text: String
    var appName: String
    var startedProcessing: Date
    /// The speech was edited after the task had been written: the task should be written again.
    var sourceEdited = false
    /// What the AI asked and the speaker explained.
    var answers: [RewriteRequest.Answer] = []
    /// The latest addition and what it was added to.
    var added: Added?
    /// Why the task could not be written. The speech is kept and can be inserted as it is.
    var problem: String?
    /// The addition was not heard: trying again means saying it again.
    var needsSpeech = false
    /// The same task keeps its place among the recent ones, however often it changes.
    var historyID = UUID()

    struct Added: Equatable {
        /// The task as the user left it, perhaps edited by hand.
        var text: String
        var source: String
        var alternative: String?
        var speech: Transcript
    }

    var needsAttention: Bool {
        problem != nil || rewrite?.question != nil || mode.hardLimit.map { TextLength.count(text) > $0 } == true
    }
}

/// The whole way from the key press to the text in another app's field.
@Observable
final class DictationController {
    static let shared = DictationController()

    private(set) var phase: Phase = .idle
    private(set) var mode: TargetMode = .universal
    private(set) var modeReason = ""
    private(set) var targetAppName = ""
    private(set) var listeningSince: Date?
    /// The text as it is spoken, for the panel.
    private(set) var live = LiveText()
    private(set) var targetBundleID: String?
    /// The task as it is being written.
    private(set) var liveDraft = ""
    private(set) var current: WorkResult?
    /// The user has read the task and is saying what to add or change. The task stays in `current` until the new one is ready.
    private(set) var isAdding = false
    /// The task before each addition, to go back.
    private(set) var earlier: [WorkResult] = []
    private(set) var recoverableSeconds: Double?
    /// Loudness for the wave: updated 30 times a second, only while recording.
    private(set) var levelSnapshot: [Float] = Array(repeating: 0, count: LevelMeter.capacity)
    let levels = LevelMeter()
    @ObservationIgnored private var meterTask: Task<Void, Never>?

    @ObservationIgnored private let settings = AppSettings.shared
    @ObservationIgnored private let engines = EngineHost.shared
    @ObservationIgnored private let capture = AudioCapture()
    @ObservationIgnored private var session: DictationSession?
    @ObservationIgnored private var feeder: Task<Void, Never>?
    @ObservationIgnored private var chunks: AsyncStream<[Float]>.Continuation?
    @ObservationIgnored private var journal: RecordingJournal?
    @ObservationIgnored private var focus: FocusSnapshot?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    @ObservationIgnored private var maxLengthTask: Task<Void, Never>?
    /// A recording instead of the microphone, for `--demo dictate`: the whole way without a panel, a sound or an insertion.
    @ObservationIgnored private var recording: [Float]?

    /// Sound is written here from the first second and deleted only after it has been processed.
    static let journalURL = URL.applicationSupportDirectory.appending(path: "Meant/Recovery/last-dictation.pcm")
    static let maxRecording: Duration = .seconds(20 * 60)

    private init() {
        checkRecovery()
    }

    // MARK: - Recording

    /// One key for the whole way: start, stop, insert.
    func toggle() {
        switch phase {
        case .listening: stop()
        case .processing: break
        case .review: insertTask()
        default: start()
        }
    }

    /// Return in the panel: the next step, whatever it is.
    func advance() {
        switch phase {
        case .listening: stop()
        case .review: insertTask()
        case .processing: break
        case .idle, .finished, .failed: cancel()
        }
    }

    func start() {
        guard !phase.isBusy else { return }
        resetTask?.cancel()
        let snapshot = FocusSnapshot.capture(settings: settings)
        focus = snapshot
        targetAppName = snapshot.appName
        (mode, modeReason) = settings.autoDetectMode ? (snapshot.detectedMode, snapshot.reason) : (settings.manualMode, "chosen in settings")
        guard engines.speechReady else {
            fail(String(localized: "The speech model isn’t downloaded yet. Open Settings → Language."))
            AppDelegate.shared?.showOnboarding(from: .permissions)
            return
        }
        (current, earlier, isAdding) = (nil, [], false)
        targetBundleID = snapshot.bundleID
        EventLog.write("start mode=\(mode.rawValue) reason=\(modeReason) app=\(snapshot.bundleID ?? "-")")
        listen()
    }

    /// Goes on with the task in the panel: what is said now is worked into it.
    func add() {
        guard phase == .review, current != nil, engines.speechReady else { return }
        isAdding = true
        EventLog.write("add")
        listen()
    }

    private func listen() {
        live = LiveText()
        liveDraft = ""
        levels.reset()
        phase = .listening
        listeningSince = .now
        startMeter()
        engines.prewarm()
        if recording == nil {
            PanelController.shared.show()
            Sounds.start()
            HotkeyCenter.shared.register(.escape, id: HotkeyID.cancel) { [weak self] phase in
                if phase == .pressed { self?.cancel() }
            }
        }

        work = Task { [weak self] in
            guard let self else { return }
            let hasSound = self.recording != nil ? true : await AudioCapture.requestAccess()
            guard hasSound else {
                self.fail(String(localized: "Meant can’t hear you. Allow the microphone in System Settings → Privacy & Security → Microphone."))
                return
            }
            do {
                let engine = try self.engines.speechEngine()
                let session = DictationSession(engine: engine, detector: EngineHost.makeDetector(), options: self.dictationOptions)
                self.session = session
                let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .unbounded)
                self.chunks = continuation
                self.feeder = Task { for await chunk in stream { await session.ingest(chunk) } }
                Task { [weak self] in
                    for await text in session.live { self?.live = text }
                }
                // A test recording must not replace the user's unfinished dictation.
                if self.recording == nil {
                    try? FileManager.default.removeItem(at: Self.journalURL)
                    self.journal = try? RecordingJournal(url: Self.journalURL)
                }
                let journal = self.journal
                let levels = self.levels
                let receive: @Sendable ([Float], Float) -> Void = { samples, level in
                    continuation.yield(samples)
                    journal?.append(samples)
                    levels.push(level)
                }
                if let recording = self.recording {
                    self.play(recording, receive)
                } else {
                    try await self.capture.start(deviceID: self.settings.inputDeviceID, handler: receive)
                }
                EventLog.write("recording")
                self.maxLengthTask = Task { [weak self] in
                    try? await Task.sleep(for: Self.maxRecording)
                    if !Task.isCancelled, self?.phase == .listening { self?.stop() }
                }
            } catch {
                await self.capture.stop()
                self.fail(error.localizedDescription)
            }
        }
    }

    /// Runs a recorded dictation in real time and returns the task with the wait after the stop.
    func dictate(_ samples: [Float], stopAfter pause: Duration, adding: Bool = false) async -> (text: String, wait: Duration) {
        recording = samples
        if adding { add() } else { start() }
        try? await Task.sleep(for: .seconds(Double(samples.count) / Double(SpeechFormat.sampleRate)) + pause)
        let stopped = ContinuousClock.now
        stop()
        while phase.isBusy, phase != .review { try? await Task.sleep(for: .milliseconds(10)) }
        return (current?.text ?? "\(phase)", ContinuousClock.now - stopped)
    }

    private var isListening: Bool { phase == .listening }

    private func play(_ samples: [Float], _ receive: @escaping @Sendable ([Float], Float) -> Void) {
        Task.detached {
            let started = ContinuousClock.now
            let step = 1_600
            for index in 0... {
                guard await self.isListening else { return }
                let from = min(index * step, samples.count), to = min(from + step, samples.count)
                receive(Array(samples[from..<to]) + [Float](repeating: 0, count: step - (to - from)), 0.5)
                try? await Task.sleep(until: started + .milliseconds(100 * (index + 1)))
            }
        }
    }

    func stop() {
        guard phase == .listening else { return }
        EventLog.write("stop")
        maxLengthTask?.cancel()
        if recording == nil { Sounds.stop() }
        phase = .processing(.transcribing)
        let started = Date.now
        let previous = work
        work = Task { [weak self] in
            guard let self else { return }
            await previous?.value
            await self.capture.stop()
            self.chunks?.finish()
            await self.feeder?.value
            self.journal?.close()
            guard let session = self.session else { return self.fail(String(localized: "Recording didn’t start. Try again.")) }
            do {
                let transcript = try await session.finish()
                EventLog.write(String(format: "transcribed audio=%.1fs tail=%.2fs compute=%.2fs segments=%d lang=%@ chars=%d",
                                      transcript.audioSeconds, transcript.tailSeconds, transcript.processingSeconds,
                                      transcript.segments, transcript.language ?? "-", transcript.text.count))
                for line in transcript.segmentLog { EventLog.write("  segment \(line)") }
                try Task.checkCancellation()
                if self.isAdding {
                    try await self.processAddition(transcript, started: started)
                } else {
                    try await self.process(source: transcript.text, kind: .speech, transcript: transcript, started: started)
                }
                self.journal?.discard()
                self.journal = nil
            } catch is CancellationError {
            } catch SpeechError.nothingHeard {
                self.journal?.discard()
                self.fail(String(localized: "No words heard. Check the microphone in Settings."))
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    func cancel() {
        EventLog.write("cancelled phase=\(phase)")
        if phase == .review || !phase.isBusy {
            finish(.idle)
            return
        }
        maxLengthTask?.cancel()
        work?.cancel()
        Task {
            await capture.stop()
            await session?.cancel()
        }
        chunks?.finish()
        journal?.discard()
        journal = nil
        // Changed their mind about the addition, not about the task.
        if isAdding { review() } else { finish(.idle) }
    }

    /// Rewrites the selected text: the result replaces the original.
    func processSelection() {
        guard !phase.isBusy else { return }
        resetTask?.cancel()
        let snapshot = FocusSnapshot.capture(settings: settings)
        focus = snapshot
        targetAppName = snapshot.appName
        (mode, modeReason) = settings.autoDetectMode ? (snapshot.detectedMode, snapshot.reason) : (settings.manualMode, "chosen in settings")
        liveDraft = ""
        live = LiveText()
        (earlier, isAdding) = ([], false)
        targetBundleID = snapshot.bundleID
        phase = .processing(.composing)
        engines.prewarm()
        HotkeyCenter.shared.register(.escape, id: HotkeyID.cancel) { [weak self] phase in
            if phase == .pressed { self?.cancel() }
        }
        let started = Date.now
        work = Task { [weak self] in
            guard let self else { return }
            // The panel appears after the copying: it takes the keyboard, and ⌘C would go to it instead of the app.
            let selection = await PasteService.copySelection()
            PanelController.shared.show()
            guard let text = selection else {
                return self.fail(String(localized: "Select the text you want to turn into a task first."))
            }
            do {
                try await self.process(source: text, kind: .text, transcript: nil, started: started)
            } catch is CancellationError {
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    // MARK: - Processing

    private var dictationOptions: DictationOptions {
        DictationOptions(language: settings.speechLanguage, candidateLanguages: settings.spokenLanguages,
                         vocabulary: settings.vocabulary, livePreview: true,
                         previewLanguage: settings.likelyLanguages.first)
    }

    private func process(source: String, kind: RewriteRequest.Kind, transcript: Transcript?, started: Date,
                         forcePreview: Bool = false) async throws {
        if let language = transcript?.language, recording == nil { settings.lastSpeechLanguage = language }
        var result = WorkResult(source: source, sourceKind: kind, transcript: transcript, rewrite: nil, mode: mode,
                                text: source, appName: targetAppName, startedProcessing: started)
        // The speech is visible at once, the task replaces it as it is written.
        current = result
        result.text = (mode.commandPrefix ?? "") + source
        // Selected text without an AI would only be replaced with itself: `rewrite` explains what is missing.
        if engines.rewrites || kind == .text {
            phase = .processing(.composing)
            do {
                let rewrite = try await rewrite(result)
                (result.rewrite, result.text) = (rewrite, rewrite.text)
                // If the speech was edited while the task was being written, that edit matters more.
                if let edited = current, edited.sourceEdited { result.source = edited.source; result.sourceEdited = true }
            } catch {
                // No connection, no credits: the speech must not be lost with the task.
                try Task.checkCancellation()
                EventLog.write("not rewritten: \(error.localizedDescription)")
                result.problem = error.localizedDescription
            }
        }
        current = result
        engines.scheduleIdleUnload()
        remember(result)
        if forcePreview || recording != nil || settings.afterDictation == .review || result.needsAttention {
            EventLog.write("review attention=\(result.needsAttention)")
            review()
        } else {
            await insert(result.text)
        }
    }

    private func processAddition(_ speech: Transcript, started: Date) async throws {
        guard var result = current else { return }
        let before = result
        func other(_ transcript: Transcript?, _ text: String) -> String { transcript?.alternative ?? text }
        let alternative = result.sourceEdited ? nil : result.transcript?.alternative
        result.added = .init(text: result.text, source: result.source, alternative: alternative, speech: speech)
        // From now on both parts are one speech: another format or an edited speech starts from all of it.
        if alternative != nil || speech.alternative != nil {
            result.transcript = result.transcript ?? speech
            result.transcript?.alternative = (alternative ?? result.source) + "\n\n" + (speech.alternative ?? speech.text)
        }
        result.source += "\n\n" + speech.text
        (result.sourceEdited, result.answers, result.problem, result.needsSpeech) = (false, [], nil, false)
        result.startedProcessing = started
        if engines.rewrites {
            phase = .processing(.composing)
            do {
                let rewrite = try await rewrite(result)
                (result.rewrite, result.text) = (rewrite, rewrite.text)
            } catch {
                try Task.checkCancellation()
                EventLog.write("not rewritten: \(error.localizedDescription)")
                result.problem = error.localizedDescription
                result.text = before.text + "\n" + speech.text
            }
        } else {
            result.text = before.text + "\n" + speech.text
        }
        try Task.checkCancellation()
        result.id = UUID()
        earlier.append(before)
        current = result
        engines.scheduleIdleUnload()
        remember(result)
        review()
    }

    private func review() {
        isAdding = false
        meterTask?.cancel()
        listeningSince = nil
        phase = .review
        HotkeyCenter.shared.unregister(id: HotkeyID.cancel)
    }

    private func remember(_ result: WorkResult) {
        guard recording == nil else { return }
        HistoryStore.shared.add(HistoryItem(id: result.historyID, source: result.source, sourceKind: result.sourceKind, result: result.text, mode: result.mode,
                                            appName: result.appName, seconds: Date.now.timeIntervalSince(result.startedProcessing)))
    }

    /// Asks the AI and shows the task as it comes.
    private func rewrite(_ result: WorkResult) async throws -> RewriteResult {
        let added = result.added
        let request = RewriteRequest(
            // An edited speech is the final word: the second opinion is about the old one.
            source: added?.source ?? result.source,
            alternative: added == nil ? (result.sourceEdited ? nil : result.transcript?.alternative) : added?.alternative, kind: result.sourceKind, mode: result.mode,
            language: result.transcript?.language ?? added?.speech.language,
            outputLanguage: settings.outputLanguage, vocabulary: settings.vocabulary, answers: result.answers,
            addition: added.map { .init(message: $0.text, text: $0.speech.text, alternative: $0.speech.alternative) })
        let rewrite = try await engines.currentRewriter().rewrite(request) { [weak self] text in
            Task { @MainActor in if let self, case .processing = self.phase { self.liveDraft = text } }
        }
        EventLog.write(String(format: "rewritten total=%.2fs first=%.2fs tokens=%d cached=%d chars=%d asks=%d", rewrite.totalSeconds, rewrite.firstTokenSeconds,
                              rewrite.stats.outputTokens ?? 0, rewrite.stats.cachedTokens ?? 0, rewrite.text.count, rewrite.question == nil ? 0 : 1))
        return rewrite
    }

    /// Inserts into the app where the key was pressed.
    func insert(_ text: String) async {
        let elapsed = current.map { Date.now.timeIntervalSince($0.startedProcessing) } ?? 0
        // The panel never took the focus from the app: once it closes, the user's own field is active again.
        PanelController.shared.close(animated: false)
        try? await Task.sleep(for: .milliseconds(90))
        let outcome = await PasteService.paste(text, into: focus?.application, mode: current?.mode ?? mode)
        EventLog.write(String(format: "inserted outcome=%@ since-stop=%.2fs chars=%d", "\(outcome)", elapsed, text.count))
        switch outcome {
        case .pasted:
            finish(.finished(String(localized: "Inserted")))
        case .copiedOnly(let reason):
            finish(.finished(reason))
        }
    }

    // MARK: - Review

    func updateText(_ text: String) { current?.text = text }

    /// The answer to a question of the AI: the task is written again with it.
    func answer(_ text: String, to question: Question) {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, !phase.isBusy else { return }
        current?.answers.append(.init(question: question.text, answer: answer))
        regenerate()
    }

    func undoAddition() {
        guard phase == .review, let before = earlier.popLast() else { return }
        current = before
        mode = before.mode
        remember(before)
    }

    /// The button next to a problem.
    func tryAgain() {
        if current?.needsSpeech == true { add() } else { regenerate() }
    }

    func regenerate() {
        guard var result = current, !phase.isBusy else { return }
        // Another speech is rewritten from the beginning, with the additions in it.
        if result.sourceEdited { result.added = nil }
        phase = .processing(.composing)
        liveDraft = ""
        result.startedProcessing = .now
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let rewrite = try await self.rewrite(result)
                (result.id, result.rewrite, result.text) = (UUID(), rewrite, rewrite.text)
                (result.sourceEdited, result.problem) = (false, nil)
            } catch {
                if Task.isCancelled { return }
                result.problem = error.localizedDescription
            }
            self.current = result
            self.remember(result)
            self.review()
        }
    }

    func insertTask() {
        guard phase == .review, let text = current?.text, !text.isEmpty else { return }
        Task { await insert(text) }
    }

    /// The speech without rewriting. For /goal the command stays in front.
    func insertSource() {
        guard let result = current else { return }
        Task { await insert((result.mode.commandPrefix ?? "") + result.source) }
    }

    func updateSource(_ text: String) {
        guard current?.source != text else { return }
        current?.source = text
        current?.sourceEdited = true
    }

    /// The format chosen by hand in the panel. Remembered for the app where the dictation goes.
    func choose(_ newMode: TargetMode) {
        if let bundleID = targetBundleID { settings.appModePins[bundleID] = newMode }
        modeReason = "chosen in the panel"
        guard mode != newMode else { return }
        mode = newMode
        guard var result = current else { return }
        result.mode = newMode
        result.added = nil
        // Every tool likes to be asked in its own way, so the task is written again.
        if result.rewrite != nil { current = result; return regenerate() }
        result.text = (newMode.commandPrefix ?? "") + result.source
        current = result
    }

    /// A recent task back in the panel, to add to it or to insert it once more.
    func reopen(_ item: HistoryItem) {
        guard !phase.isBusy else { return }
        resetTask?.cancel()
        let snapshot = FocusSnapshot.capture(settings: settings)
        focus = snapshot
        (targetAppName, targetBundleID, mode, modeReason) = (snapshot.appName, snapshot.bundleID, item.mode, "reopened")
        current = WorkResult(source: item.source, sourceKind: item.sourceKind, rewrite: RewriteResult(text: item.result), mode: item.mode, text: item.result,
                             appName: snapshot.appName, startedProcessing: .now, historyID: item.id)
        earlier = []
        PanelController.shared.show()
        review()
    }

    // MARK: - Recovery after a crash

    func checkRecovery() {
        let size = (try? Self.journalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let seconds = Double(size / 2) / Double(SpeechFormat.sampleRate)
        recoverableSeconds = seconds >= 1 ? seconds : nil
    }

    func recover() {
        guard !phase.isBusy, let samples = try? RecordingJournal.read(Self.journalURL), !samples.isEmpty else { return }
        focus = FocusSnapshot.capture(settings: settings)
        targetAppName = focus?.appName ?? ""
        mode = settings.autoDetectMode ? focus?.detectedMode ?? .universal : settings.manualMode
        phase = .processing(.transcribing)
        live = LiveText()
        targetBundleID = focus?.bundleID
        PanelController.shared.show()
        engines.prewarm()
        let started = Date.now
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let engine = try self.engines.speechEngine()
                let session = DictationSession(engine: engine, detector: EngineHost.makeDetector(), options: self.dictationOptions)
                for start in stride(from: 0, to: samples.count, by: 16_000) {
                    await session.ingest(Array(samples[start..<min(samples.count, start + 16_000)]))
                }
                let transcript = try await session.finish()
                // A recovered recording is always shown first: by now the user may be in another field.
                try await self.process(source: transcript.text, kind: .speech, transcript: transcript, started: started,
                                       forcePreview: true)
                try? FileManager.default.removeItem(at: Self.journalURL)
                self.recoverableSeconds = nil
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    // MARK: - State

    func demoSet(phase: Phase? = nil, mode: TargetMode? = nil, app: String? = nil, draft: String? = nil, result: WorkResult? = nil) {
        if let phase { self.phase = phase }
        if let mode { self.mode = mode }
        if let app { targetAppName = app }
        if let draft { liveDraft = draft }
        if let result { current = result }
        if phase == .listening {
            listeningSince = .now.addingTimeInterval(-7)
            startMeter()
        }
    }

    private func fail(_ message: String) {
        EventLog.write("failed \(message)")
        Sounds.error()
        // An addition that did not work out must not take the task with it.
        if isAdding, current != nil {
            current?.problem = message
            current?.needsSpeech = true
            return review()
        }
        finish(.failed(message))
    }

    private func startMeter() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.phase == .listening {
                self.levelSnapshot = self.levels.values
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func finish(_ final: Phase) {
        meterTask?.cancel()
        HotkeyCenter.shared.unregister(id: HotkeyID.cancel)
        listeningSince = nil
        isAdding = false
        phase = final
        engines.scheduleIdleUnload()
        resetTask?.cancel()
        switch final {
        case .idle:
            PanelController.shared.close()
        case .finished, .failed:
            let delay: Duration = if case .failed = final { .seconds(5) } else { .seconds(1.2) }
            resetTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, !self.phase.isBusy else { return }
                self.phase = .idle
                PanelController.shared.close()
            }
        default:
            break
        }
    }
}

enum HotkeyID {
    static let toggle: UInt32 = 1
    static let selection: UInt32 = 2
    static let cancel: UInt32 = 3
}

extension DictationController {
    /// Demo states for screenshots. They record and insert nothing.
    func demo(_ scene: String) {
        let rewrite = RewriteResult(text: Demo.sampleTask)
        let transcript = Transcript(text: Demo.sampleSource, language: "en", audioSeconds: 28, tailSeconds: 0.8,
                                    processingSeconds: 4.1, segments: 3)
        demoSet(mode: .claudeCode, app: "Ghostty")
        targetBundleID = "com.mitchellh.ghostty"
        let result = WorkResult(source: Demo.sampleSource, sourceKind: .speech, transcript: transcript, rewrite: rewrite,
                                mode: .claudeCode, text: rewrite.text, appName: "Ghostty", startedProcessing: .now)
        switch scene {
        case "panel-listening", "panel-listening-empty":
            if scene == "panel-listening" {
                live = LiveText(confirmed: "So, um, we have a Laravel app with a RabbitMQ queue. When the worker crashes it should retry three times, no wait, five times,",
                                tentative: "with exponential backoff from ten seconds")
            }
            demoSet(phase: .listening)
            Task { [levels] in
                var t = 0.0
                while true {
                    t += 0.11
                    levels.push(Float(0.35 + 0.3 * sin(t) + 0.25 * sin(t * 3.1)))
                    try? await Task.sleep(for: .milliseconds(33))
                }
            }
            PanelController.shared.show()
        case "panel-adding":
            demoSet(result: result)
            isAdding = true
            live = LiveText(confirmed: "Oh, and make it three attempts after all, and add", tentative: "a metric for the queue length")
            demoSet(phase: .listening)
            PanelController.shared.show()
        case "panel-long", "panel-drag":
            demoSet(phase: .listening)
            live = LiveText()
            PanelController.shared.show()
            if scene == "panel-drag" {
                Task {
                    let width = NSScreen.main?.visibleFrame.width ?? 1_440
                    try? await Task.sleep(for: .seconds(2))
                    let frame = NSScreen.main?.visibleFrame ?? .zero
                    print("panel takes clicks (panel, near its shadow, centre, corner, side):", PanelController.shared.demoClicks(at: [
                        CGPoint(x: frame.midX, y: frame.minY + 72), CGPoint(x: frame.midX, y: frame.minY + 260), CGPoint(x: frame.midX, y: frame.midY + 100),
                        CGPoint(x: frame.minX + 30, y: frame.maxY - 30), CGPoint(x: frame.minX + 60, y: frame.minY + 80)]))
                    fflush(stdout)
                    await PanelController.shared.demoDrag(from: CGPoint(x: width / 2, y: 72), to: CGPoint(x: width / 2 - 300, y: 700))
                    try? await Task.sleep(for: .seconds(3))
                    // Beyond the corner of the screen: it has to come back.
                    let top = (NSScreen.main?.visibleFrame.height ?? 900) - settings.panelSpot.edge
                    await PanelController.shared.demoDrag(from: CGPoint(x: width / 2 - 100, y: top - 8), to: CGPoint(x: width + 200, y: -100))
                }
            }
            Task {
                let words = Array(repeating: Demo.sampleSource, count: 4).joined(separator: " ").split(separator: " ")
                for count in stride(from: 1, to: words.count, by: 1) {
                    let done = count / 24 * 24
                    live = LiveText(confirmed: words[..<done].joined(separator: " "), tentative: words[done..<count].joined(separator: " "))
                    try? await Task.sleep(for: .milliseconds(60))
                }
            }
        case "panel-composing":
            current = result
            current?.text = ""
            demoSet(phase: .processing(.composing), draft: String(Demo.sampleTask.prefix(70)))
            PanelController.shared.show()
        case "panel-review", "panel-review-goal", "panel-review-edited", "panel-review-question", "panel-review-problem", "panel-review-added":
            demoSet(result: result)
            if scene == "panel-review-problem" {
                current?.rewrite = nil
                current?.text = Demo.sampleSource
                current?.problem = LanguageModelError.noCredits.localizedDescription
            }
            if scene == "panel-review-question" {
                current?.rewrite?.question = Question(text: String(localized: "Where should the logs go?"), options: ["Sentry", "Century"])
            }
            demoSet(phase: .review)
            if scene == "panel-review-goal" { demoSet(mode: .claudeGoal); current?.mode = .claudeGoal; current?.text = Demo.sampleGoal }
            if scene == "panel-review-edited" { current?.sourceEdited = true }
            if scene == "panel-review-added" { earlier = [result] }
            PanelController.shared.show()
        case "panel-failed":
            demoSet(phase: .failed(String(localized: "No words heard. Check the microphone in Settings.")))
            PanelController.shared.show()
        default:
            break
        }
    }
}
