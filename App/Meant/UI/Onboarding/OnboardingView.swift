import AVFoundation
import MeantSpeech
import SwiftUI

/// First launch: what it is, two permissions, a key, a try. The speech models download by themselves meanwhile.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case story, permissions, ai, trial }

    @State var step: Step
    let settings: AppSettings
    let models: ModelStore
    let account: AIAccount
    let onDone: () -> Void

    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var accessibility = Accessibility.isTrusted
    @State private var trial = ""
    @FocusState private var trialFocused: Bool

    static let size = CGSize(width: 680, height: 600)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) { page }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(step)
                .transition(.opacity)
            footer
        }
        .padding(.horizontal, 36)
        .padding(.top, 44)
        .padding(.bottom, 26)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.smooth(duration: 0.3), value: step)
        .onAppear {
            missing.forEach(models.download)
            if account.status == .disconnected { account.check() }
        }
        // Permissions are granted in System Settings: look once a second whether they have appeared.
        .task {
            while !Task.isCancelled {
                accessibility = Accessibility.isTrusted
                microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .story:
            title("Say it the way you think", "Meant turns tangled speech into a clear task for Claude Code, ChatGPT or any other AI.")
            StoryStage()
            HStack(alignment: .top, spacing: 18) {
                point("command", "One key in any app", "Speak where you type")
                point("sparkles", "Gets what you meant", "The last decision counts")
                point("lock.fill", "Your voice stays here", "Only text goes to your AI")
            }
        case .permissions:
            title("Two permissions", "macOS will ask, you allow. Everything else happens by itself.")
            Card {
                permission("mic.fill", .red, "Microphone", "To hear you. It is on only while you dictate", done: microphone == .authorized) {
                    if microphone == .notDetermined {
                        Button("Allow") {
                            Task {
                                _ = await AudioCapture.requestAccess()
                                microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                            }
                        }
                    } else {
                        Button("Open System Settings") { open("Privacy_Microphone") }
                    }
                }
                permission("cursorarrow.rays", .blue, "Accessibility", "To type the task where your cursor is. Switch Meant on in the list", done: accessibility) {
                    Button("Allow") {
                        Accessibility.requestTrust()
                        open("Privacy_Accessibility")
                    }
                }
            }
            Card {
                permission("waveform", .accentColor, "Speech recognition", modelsDetail, done: missing.isEmpty) {
                    if let progress { ProgressView(value: progress).frame(width: 130) } else { Button("Download") { missing.forEach(models.download) } }
                }
            }
        case .ai:
            title("Connect your AI", "It writes the task from your words. One dollar is enough for thousands of dictations.")
            AccountCard(account: account, entry: Demo.keyEntry)
            if account.isConnected { ModelChoice(account: account) }
            else {
                Text("You can do it later in Settings. Until then Meant inserts your words as you said them.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .trial:
            title("Try it", nil)
            HStack(spacing: 8) {
                Text("Tap")
                KeyCaps(parts: settings.pushToTalk == .off ? settings.toggleShortcut.parts : [settings.pushToTalk.short]).scaleEffect(1.3).padding(.horizontal, 8)
                Text("and say what you need. Tap again to finish.")
            }
            .font(.system(size: 15))
            TextEditor(text: $trial)
                .font(.system(size: 16))
                .lineSpacing(4)
                .focused($trialFocused)
                .scrollContentBackground(.hidden)
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 220)
                .background(.primary.opacity(0.045), in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(trialFocused ? 0.8 : 0), lineWidth: 1.5) }
                .overlay(alignment: .topLeading) {
                    if trial.isEmpty {
                        Text("“Um, write to the landlord that the heating hasn’t worked for a week, no, ten days, polite but firm”")
                            .font(.system(size: 16)).foregroundStyle(.tertiary).padding(20).allowsHitTesting(false)
                    }
                }
                .onAppear { trialFocused = true }
            Text("Forgot something? Press Add in the window and say it: the task will change. It works the same in every app, and Meant lives in the menu bar.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func title(_ text: LocalizedStringKey, _ detail: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(text).font(.system(size: 28, weight: .bold))
            if let detail { Text(detail).font(.system(size: 14.5)).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func point(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func permission(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, done: Bool,
                            @ViewBuilder action: () -> some View) -> some View {
        permission(symbol, color, title, Text(detail), done: done, action: action)
    }

    private func permission(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ detail: Text, done: Bool,
                            @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(color.gradient, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14.5, weight: .semibold))
                detail.font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green).accessibilityLabel("Done") }
            else { action().controlSize(.large) }
        }
        .padding(.vertical, 5)
        .animation(.smooth, value: done)
    }

    // MARK: - Moving on

    private var footer: some View {
        HStack(spacing: 7) {
            ForEach(Step.allCases, id: \.self) { item in
                Capsule().fill(item == step ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.15))).frame(width: item == step ? 20 : 7, height: 7)
            }
            Spacer()
            if step != .story { Button("Back") { move(-1) }.controlSize(.extraLarge) }
            if isDone {
                Button(step == .trial ? "Done" : step == .story ? "Start" : "Continue") { move(1) }
                    .controlSize(.extraLarge).buttonStyle(.borderedProminent).keyboardShortcut(step == .trial ? nil : .defaultAction)
            } else {
                Button("Later") { move(1) }.controlSize(.extraLarge)
            }
        }
    }

    private var isDone: Bool {
        switch step {
        case .story, .trial: true
        case .permissions: microphone == .authorized && accessibility
        case .ai: account.isConnected
        }
    }

    private func move(_ by: Int) {
        if let next = Step(rawValue: step.rawValue + by) { step = next } else { onDone() }
    }

    // MARK: - Models

    private var needed: [ModelSpec] { EngineHost.shared.neededModels }
    private var missing: [ModelSpec] { needed.filter { !models.isReady($0) } }

    /// Progress of all downloads as one number, by size.
    private var progress: Double? {
        guard missing.contains(where: { if case .downloading = models.status($0) { true } else { false } }) else { return nil }
        let done = needed.reduce(0.0) { sum, spec in
            switch models.status(spec) {
            case .ready: sum + Double(spec.bytes)
            case .downloading(let value): sum + value * Double(spec.bytes)
            default: sum
            }
        }
        return done / Double(needed.map(\.bytes).reduce(0, +))
    }

    private var modelsDetail: Text {
        for spec in missing { if case .failed(let message) = models.status(spec) { return Text(verbatim: message) } }
        if missing.isEmpty { return Text("Works on this Mac without internet") }
        return Text("Downloads by itself, \(ModelStore.format(missing.map(\.bytes).reduce(0, +))) once. You can go on")
    }

    private func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
