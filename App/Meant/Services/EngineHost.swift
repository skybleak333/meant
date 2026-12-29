import Foundation
import MeantCore
import MeantSpeech

/// Owns the speech models and the connection to the AI. Prepares them ahead of time, unloads the models when idle.
final class EngineHost {
    static let shared = EngineHost()

    private let store = ModelStore.shared
    private let settings = AppSettings.shared
    private let account = AIAccount.shared
    private var speech: (any SpeechEngine)?
    private var speechKey: String?
    private var rewriter: Rewriter?
    private var rewriterKey: [String] = []
    private var idleTask: Task<Void, Never>?

    private init() {}

    /// One recognizer is enough to start: the other one joins in when it has been downloaded.
    var speechReady: Bool { ([ModelCatalog.gigaAM] + ModelCatalog.packs).contains(where: store.isReady) }

    /// The models for the current settings that are not here yet.
    var missingModels: [ModelSpec] { neededModels.filter { !store.isReady($0) } }
    var neededModels: [ModelSpec] { ModelCatalog.speech(for: settings.likelyLanguages) }

    var rewrites: Bool { settings.rewriteEnabled && account.isConnected }

    func speechEngine() throws -> any SpeechEngine {
        guard speechReady else { throw SpeechError.modelMissing(ModelCatalog.gigaAM.fileName) }
        let hasMain = store.isReady(ModelCatalog.gigaAM)
        let languages = settings.spokenLanguages, own = settings.likelyLanguages
        let key = "\(hasMain)|\(languages.joined(separator: ","))|\(own.joined(separator: ","))"
        if let speech, speechKey == key { return speech }
        let old = speech
        Task { await old?.unload() }
        // A language nobody has spoken here before: its pack of 30–40 MB is downloaded right away.
        let second = TinyASREngine(own: own) { pack in try await ModelStore.shared.obtain(ModelCatalog.spec(for: pack)) }
        let engine = RoutedEngine(main: hasMain ? GigaAMEngine(modelURL: store.url(for: ModelCatalog.gigaAM)) : nil, second: second,
                                  candidateLanguages: languages)
        speech = engine
        speechKey = key
        return engine
    }

    /// A new detector for every dictation: Silero has a state of its own, and it cannot be shared.
    nonisolated static func makeDetector() -> sending any VoiceActivityDetecting {
        if let silero = SileroVAD() { return silero }
        return EnergyVAD()
    }

    /// The rewriter for the current service, key and model. It stays the same between dictations to keep the connection open.
    func currentRewriter() throws -> Rewriter {
        guard account.isConnected, !account.model.isEmpty, let client = account.client else { throw LanguageModelError.notConfigured }
        let key = [account.service.rawValue, account.key, account.model, account.address]
        if let rewriter, rewriterKey == key { return rewriter }
        let rewriter = Rewriter(model: client)
        self.rewriter = rewriter
        rewriterKey = key
        return rewriter
    }

    /// While the user speaks, the speech models load and the connection to the AI opens.
    func prewarm() {
        idleTask?.cancel()
        if let engine = try? speechEngine() { Task { try? await engine.load() } }
        if rewrites, let rewriter = try? currentRewriter() { Task { await rewriter.prepare() } }
    }

    /// The speech models leave the memory after ten minutes without use.
    func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            await self?.speech?.unload()
        }
    }

    /// Cleanup before quitting: speech contexts must be closed before the process ends.
    func shutdown() async {
        idleTask?.cancel()
        await speech?.unload()
    }
}
