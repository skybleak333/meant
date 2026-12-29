import MeantCore
import MeantSpeech
import ServiceManagement
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case ai, dictation, language, apps, general
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .ai: "AI"
        case .dictation: "Dictation"
        case .language: "Language"
        case .apps: "Apps"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .ai: "sparkles"
        case .dictation: "mic.fill"
        case .language: "globe"
        case .apps: "macwindow"
        case .general: "gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .ai: .accentColor
        case .dictation: .red
        case .language: .blue
        case .apps: .teal
        case .general: .gray
        }
    }
}

/// Names of the pages on the left, one page of cards on the right.
struct SettingsView: View {
    @State var pane: SettingsPane
    let settings: AppSettings
    let models: ModelStore
    let account: AIAccount

    static let size = CGSize(width: 800, height: 580)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(pane.title).font(.system(size: 24, weight: .bold))
                    page
                }
                .padding(.horizontal, 28)
                .padding(.top, 34)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(pane)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .toggleStyle(.switch)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                AppGlyph(size: 26)
                Text(verbatim: "Meant").font(.system(size: 15, weight: .semibold))
            }
            .padding(.leading, 8)
            .padding(.bottom, 12)
            ForEach(SettingsPane.allCases) { item in
                Button { pane = item } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(item.color.gradient, in: .rect(cornerRadius: 6))
                        Text(item.title).font(.system(size: 13.5))
                        Spacer(minLength: 0)
                        if item == .ai, !account.isConnected {
                            Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel("Not connected")
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                    .background(.primary.opacity(pane == item ? 0.10 : 0), in: .rect(cornerRadius: 9))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .frame(width: 196)
        .background(.regularMaterial)
    }

    @ViewBuilder private var page: some View {
        switch pane {
        case .ai: AISettings(account: account, settings: settings)
        case .dictation: DictationSettings(settings: settings)
        case .language: LanguageSettings(settings: settings, models: models)
        case .apps: AppsSettings(settings: settings)
        case .general: GeneralSettings(settings: settings, history: .shared)
        }
    }
}

private struct Caption: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct SectionTitle: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).font(.system(size: 14, weight: .semibold)).padding(.top, 6) }
}

// MARK: - AI

struct AISettings: View {
    let account: AIAccount
    @Bindable var settings: AppSettings

    var body: some View {
        Group {
            Caption("Your own AI turns speech into a clear task. Meant sends it the text of what you said, never the sound.")
            AccountCard(account: account, entry: Demo.keyEntry)
            if account.isConnected {
                SectionTitle("Model")
                ModelChoice(account: account)
            }
            Card {
                Row("Write tasks with the AI", "When off, your words are inserted as you said them") {
                    Toggle("Write tasks with the AI", isOn: $settings.rewriteEnabled)
                }
            }
            Caption("The service bills your account. The key stays in the keychain of this Mac.")
        }
        .onAppear { if account.status == .disconnected { account.check() } }
    }
}

// MARK: - Dictation

private struct DictationSettings: View {
    @Bindable var settings: AppSettings
    @State private var devices = AudioCapture.devices

    var body: some View {
        Group {
            Card {
                Row("Dictation key", "Tap to start, tap to finish. Or hold it while you speak") {
                    Picker("Dictation key", selection: $settings.pushToTalk) { ForEach(PushToTalkKey.allCases) { Text($0.title).tag($0) } }.fixedSize()
                }
                Row("Dictation shortcut") { ShortcutRecorder(shortcut: $settings.toggleShortcut) }
                Row("Rewrite selected text") { ShortcutRecorder(shortcut: $settings.selectionShortcut) }
                if let conflict = settings.toggleShortcut.knownConflict ?? settings.selectionShortcut.knownConflict {
                    Label(conflict, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(.orange)
                }
            }
            Card {
                Row("Show the task before inserting it", "When off, it is inserted right away, unless something looks wrong") {
                    Toggle("Show the task before inserting it", isOn: showsFirst)
                }
                Row("Sounds") { Toggle("Sounds", isOn: $settings.soundsEnabled) }
                Row("Microphone") {
                    Picker("Microphone", selection: $settings.inputDeviceID) {
                        Text("System default").tag(String?.none)
                        ForEach(devices) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .fixedSize()
                }
            }
            if settings.panelSpot != PanelSpot() {
                Card { Row("Dictation window", "You moved it") { Button("Put it back") { settings.panelSpot = PanelSpot() } } }
            }
        }
        .onChange(of: settings.toggleShortcut) { AppDelegate.shared?.registerHotkeys() }
        .onChange(of: settings.selectionShortcut) { AppDelegate.shared?.registerHotkeys() }
        .onChange(of: settings.pushToTalk) { AppDelegate.shared?.registerHotkeys() }
    }

    private var showsFirst: Binding<Bool> {
        Binding(get: { settings.afterDictation == .review }, set: { settings.afterDictation = $0 ? .review : .insert })
    }
}

/// Click, then press the new shortcut.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            if recording {
                Text("Press the keys").foregroundStyle(.secondary).frame(minWidth: 110)
            } else {
                KeyCaps(parts: shortcut.parts).frame(minWidth: 110)
            }
        }
        .help("Click, then press a new shortcut with ⌃, ⌥ or ⌘")
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotkeyCenter.shared.unregister(id: HotkeyID.toggle)
        HotkeyCenter.shared.unregister(id: HotkeyID.selection)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53, flags.isEmpty {
                stop()
                return nil
            }
            guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
            shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { AppDelegate.shared?.registerHotkeys() }
        recording = false
    }
}

// MARK: - Language

private struct LanguageSettings: View {
    @Bindable var settings: AppSettings
    let models: ModelStore
    @State private var newTerm = ""

    /// What the languages of this person need, and the packs downloaded for others.
    private var speechModels: [ModelSpec] {
        let needed = ModelCatalog.speech(for: settings.likelyLanguages)
        return needed + ModelCatalog.packs.filter { models.isReady($0) && !needed.contains($0) }
    }

    var body: some View {
        Group {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Row("I speak", "Meant recognizes the language by itself. List yours if it guesses wrong") {
                        Menu(settings.spokenLanguages.isEmpty ? "Any language" : "Add a language") {
                            LanguageOptions(hidden: settings.spokenLanguages) { code in
                                settings.spokenLanguages.append(code)
                                for spec in ModelCatalog.speech(for: [code]) where !models.isReady(spec) { models.download(spec) }
                            }
                        }
                        .fixedSize()
                    }
                    if !settings.spokenLanguages.isEmpty {
                        Flow { ForEach(settings.spokenLanguages, id: \.self) { code in Chip(title: Languages.name(code)) { settings.spokenLanguages.removeAll { $0 == code } } } }
                    }
                }
                Row("Write tasks in") { LanguagePicker(selection: $settings.outputLanguage).fixedSize() }
            }
            SectionTitle("My words")
            Caption("Names, products and terms. The AI will know how you spell them.")
            Card {
                TextField("Add a word", text: $newTerm, prompt: Text("Add a word: RabbitMQ, Laravel…"))
                    .textFieldStyle(.plain).font(.system(size: 13.5)).labelsHidden().frame(minHeight: 26).onSubmit(add)
                if !settings.vocabulary.isEmpty {
                    Flow { ForEach(settings.vocabulary, id: \.self) { term in Chip(title: term) { settings.vocabulary.removeAll { $0 == term } } } }.padding(.vertical, 2)
                }
            }
            SectionTitle("Speech recognition")
            Caption("Works on this Mac without internet.")
            Card { ForEach(speechModels) { ModelRow(spec: $0, models: models) } }
        }
        .onAppear { models.refresh() }
    }

    private func add() {
        let terms = newTerm.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for term in terms where !settings.vocabulary.contains(term) { settings.vocabulary.append(term) }
        newTerm = ""
    }
}

private struct ModelRow: View {
    let spec: ModelSpec
    let models: ModelStore

    var body: some View {
        Row(Text(verbatim: spec.title), detail) {
            switch models.status(spec) {
            case .ready:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Downloaded")
            case .downloading(let progress):
                HStack {
                    ProgressView(value: progress).frame(width: 90)
                    Button { models.cancel(spec) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Stop the download")
                }
            case .missing, .failed:
                Button("Download \(ModelStore.format(spec.bytes))") { models.download(spec) }
            }
        }
    }

    private var detail: Text {
        if case .failed(let message) = models.status(spec) { Text(verbatim: message).foregroundStyle(.red) } else { Text(verbatim: spec.detail) }
    }
}

// MARK: - Apps

private struct AppsSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Group {
            Caption("Every tool likes to be asked in its own way. Meant sees which one is open: Claude Code in a terminal, ChatGPT in a browser tab, Cursor.")
            Card {
                Row("Write tasks for") {
                    Picker("Write tasks for", selection: $settings.fixedMode) {
                        Text("The app I dictate into").tag(TargetMode?.none)
                        Divider()
                        ForEach(TargetMode.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .fixedSize()
                }
            }
            if settings.fixedMode == nil {
                SectionTitle("Always the same format in")
                Card {
                    ForEach(settings.appModePins.keys.sorted(), id: \.self) { bundleID in
                        HStack(spacing: 10) {
                            TargetAppIcon(bundleID: bundleID)
                            Text(verbatim: appName(bundleID)).font(.system(size: 13.5))
                            Spacer()
                            Picker(appName(bundleID), selection: Binding(get: { settings.appModePins[bundleID] ?? .universal },
                                                                          set: { settings.appModePins[bundleID] = $0 })) {
                                ForEach(TargetMode.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            Button { settings.appModePins[bundleID] = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(appName(bundleID))")
                        }
                        .frame(minHeight: 26)
                    }
                    Button("Add an app…", action: addApp).buttonStyle(.link).frame(minHeight: 26)
                }
            }
        }
    }

    private func appName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        } ?? bundleID
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        settings.appModePins[bundleID] = .universal
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    let history: HistoryStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showsLicenses = false

    var body: some View {
        Group {
            Card {
                Row("Open at login") {
                    Toggle("Open at login", isOn: $launchAtLogin).onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                }
                Row("Appearance") {
                    Picker("Appearance", selection: $settings.appearance) { ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) } }.fixedSize()
                }
            }
            Card {
                Row("Keep the last 50 tasks", "They stay on this Mac and are at hand in the menu") { Toggle("Keep the last 50 tasks", isOn: $settings.keepHistory) }
                if !history.items.isEmpty {
                    Row("Saved on this Mac: \(history.items.count)") { Button("Clear") { history.clear() } }
                }
            }
            Card {
                Row("Introduction") { Button("Show again") { AppDelegate.shared?.showOnboarding(from: .story) } }
                Row("Meant \(Self.version)") {
                    Button("Licenses") { showsLicenses = true }
                        .popover(isPresented: $showsLicenses) { Licenses().padding(16) }
                }
            }
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct Licenses: View {
    var body: some View {
        Text(verbatim: """
        Meant: GPL-3.0-or-later
        TinyASR: GPL-3.0-or-later, Dmytro Karaush, Telegram
        transcribe.cpp: MIT
        GigaAM Multilingual v2: MIT, Sber
        Silero VAD: MIT
        """)
        .font(.callout)
        .lineSpacing(3)
        .textSelection(.enabled)
    }
}
