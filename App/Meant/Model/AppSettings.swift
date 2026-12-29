import AppKit
import MeantCore
import Observation

enum AfterDictation: String, Codable {
    case review, insert
}

enum AppearanceChoice: String, CaseIterable, Identifiable, Codable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: String(localized: "Same as the system")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// App settings. They live in UserDefaults; the AI service has a file of its own, `AIAccount`.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults = UserDefaults.standard

    var autoDetectMode: Bool { didSet { save(autoDetectMode, "autoDetectMode") } }
    var manualMode: TargetMode { didSet { save(manualMode.rawValue, "manualMode") } }
    /// The one format for every app. `nil`: Meant looks at the app you dictate into.
    var fixedMode: TargetMode? {
        get { autoDetectMode ? nil : manualMode }
        set {
            autoDetectMode = newValue == nil
            if let newValue { manualMode = newValue }
        }
    }
    var appModePins: [String: TargetMode] { didSet { save(appModePins.mapValues(\.rawValue), "appModePins") } }
    /// `nil`: the language of the speech.
    var outputLanguage: String? { didSet { save(outputLanguage, "outputLanguage") } }
    /// Languages the user speaks. Empty: any. One: nothing to detect. Several: detection chooses among them.
    var spokenLanguages: [String] { didSet { save(spokenLanguages, "candidateLanguages"); save(nil, "speechLanguage") } }
    /// The languages this person most likely speaks, the likeliest first: the last one spoken, then those from the settings or of the Mac.
    var likelyLanguages: [String] {
        let known = spokenLanguages.isEmpty ? Languages.system + ["en"] : spokenLanguages
        let last = lastSpeechLanguage.flatMap { spokenLanguages.isEmpty || spokenLanguages.contains($0) ? $0 : nil }
        return ([last].compactMap { $0 } + known).reduce(into: []) { if Languages.spoken.contains($1), !$0.contains($1) { $0.append($1) } }
    }
    var speechLanguage: String? { spokenLanguages.count == 1 ? spokenLanguages[0] : nil }
    var afterDictation: AfterDictation { didSet { save(afterDictation.rawValue, "afterDictation") } }
    /// The language of the previous dictation: live text starts with it until the new language is known.
    var lastSpeechLanguage: String? { didSet { save(lastSpeechLanguage, "lastSpeechLanguage") } }
    var rewriteEnabled: Bool { didSet { save(rewriteEnabled, "rewriteEnabled") } }
    var toggleShortcut: Shortcut { didSet { saveCodable(toggleShortcut, "toggleShortcut") } }
    var selectionShortcut: Shortcut { didSet { saveCodable(selectionShortcut, "selectionShortcut") } }
    var pushToTalk: PushToTalkKey { didSet { save(pushToTalk.rawValue, "pushToTalk") } }
    var soundsEnabled: Bool { didSet { save(soundsEnabled, "soundsEnabled") } }
    var keepHistory: Bool { didSet { save(keepHistory, "keepHistory") } }
    var vocabulary: [String] { didSet { save(vocabulary, "vocabulary") } }
    var panelSpot: PanelSpot { didSet { saveCodable(panelSpot, "panelSpot") } }
    var inputDeviceID: String? { didSet { save(inputDeviceID, "inputDeviceID") } }
    var appearance: AppearanceChoice { didSet { save(appearance.rawValue, "appearance"); applyAppearance() } }
    var hasCompletedOnboarding: Bool { didSet { save(hasCompletedOnboarding, "hasSeenIntroduction") } }

    private init() {
        let d = UserDefaults.standard
        autoDetectMode = d.object(forKey: "autoDetectMode") as? Bool ?? true
        manualMode = d.string(forKey: "manualMode").flatMap(TargetMode.init(rawValue:)) ?? .universal
        appModePins = (d.dictionary(forKey: "appModePins") as? [String: String] ?? [:]).compactMapValues(TargetMode.init(rawValue:))
        outputLanguage = d.string(forKey: "outputLanguage")
        // Any language by default: the system list may hold English alone, and then other speech would be forced into English.
        // "speechLanguage" is the single fixed language of version 1.0.
        spokenLanguages = d.string(forKey: "speechLanguage").map { [$0] } ?? d.stringArray(forKey: "candidateLanguages") ?? []
        afterDictation = d.string(forKey: "afterDictation").flatMap(AfterDictation.init(rawValue:)) ?? .review
        lastSpeechLanguage = d.string(forKey: "lastSpeechLanguage")
        rewriteEnabled = d.object(forKey: "rewriteEnabled") as? Bool ?? true
        toggleShortcut = Self.load("toggleShortcut") ?? .toggleDefault
        selectionShortcut = Self.load("selectionShortcut") ?? .selectionDefault
        pushToTalk = d.string(forKey: "pushToTalk").flatMap(PushToTalkKey.init(rawValue:)) ?? .rightOption
        soundsEnabled = d.object(forKey: "soundsEnabled") as? Bool ?? true
        keepHistory = d.object(forKey: "keepHistory") as? Bool ?? true
        vocabulary = d.stringArray(forKey: "vocabulary") ?? []
        panelSpot = Self.load("panelSpot") ?? PanelSpot()
        inputDeviceID = d.string(forKey: "inputDeviceID")
        appearance = d.string(forKey: "appearance").flatMap(AppearanceChoice.init(rawValue:)) ?? .system
        // A key of its own since version 1.1: the AI has to be connected, so everybody sees the introduction once more.
        hasCompletedOnboarding = d.bool(forKey: "hasSeenIntroduction")
    }

    func applyAppearance() {
        NSApp?.appearance = appearance.appearance
    }

    private func save(_ value: Any?, _ key: String) {
        guard !Demo.isOn else { return }
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func saveCodable<T: Encodable>(_ value: T, _ key: String) {
        save(try? JSONEncoder().encode(value), key)
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
