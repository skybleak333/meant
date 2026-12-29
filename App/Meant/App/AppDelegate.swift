import AppKit
import MeantCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) weak var shared: AppDelegate?
    private var onboarding: NSWindow?
    private let settings = AppSettings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Diagnostics: which format would be chosen for the active window. Records and inserts nothing.
        if CommandLine.arguments.contains("--print-focus") {
            let snapshot = FocusSnapshot.capture(settings: settings)
            print("app=\(snapshot.bundleID ?? "-") title=\(snapshot.windowTitle ?? "-") mode=\(snapshot.detectedMode.rawValue) reason=\(snapshot.reason)")
            exit(0)
        }
        settings.applyAppearance()
        if let override = Demo.appearanceOverride { NSApp.appearance = override }
        ModelStore.shared.removeObsolete()
        registerHotkeys()
        if Demo.run() { return }
        // An update may need other models than the version before it: get them without asking again.
        if settings.hasCompletedOnboarding { EngineHost.shared.missingModels.forEach(ModelStore.shared.download) }
        if !settings.hasCompletedOnboarding {
            showOnboarding()
        } else if !Accessibility.isTrusted || !EngineHost.shared.speechReady {
            showOnboarding(from: .permissions)
        }
    }

    func registerHotkeys() {
        let controller = DictationController.shared
        var pressedAt: Date?
        HotkeyCenter.shared.register(settings.toggleShortcut, id: HotkeyID.toggle) { phase in
            switch phase {
            case .pressed:
                pressedAt = .now
                controller.toggle()
            case .released:
                // Held for more than half a second: this was push-to-talk, and letting go ends the recording.
                if let pressedAt, Date.now.timeIntervalSince(pressedAt) > 0.5, controller.phase == .listening { controller.stop() }
                pressedAt = nil
            }
        }
        HotkeyCenter.shared.register(settings.selectionShortcut, id: HotkeyID.selection) { phase in
            if phase == .pressed { controller.processSelection() }
        }
        HotkeyCenter.shared.watchHold(settings.pushToTalk, onTap: { controller.toggle() }, onStart: {
            // With a task in the panel a tap inserts it, and holding the key adds to it.
            if controller.phase == .review { controller.add() } else if !controller.phase.isBusy { controller.start() }
        }, onStop: {
            if controller.phase == .listening { controller.stop() }
        })
    }

    func showOnboarding(from step: OnboardingView.Step = .story) {
        onboarding?.close()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "Meant"
        window.show(OnboardingView(step: step, settings: settings, models: .shared, account: .shared) { [weak self] in
            self?.settings.hasCompletedOnboarding = true
            self?.onboarding?.close()
            self?.onboarding = nil
        }, size: OnboardingView.size)
        window.center()
        onboarding = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await EngineHost.shared.shutdown()
            reply()
        }
        // If quitting started inside a task of the main queue, the task above cannot begin until the quit itself is over, and the process
        // hangs forever. A timer lives in the run loop, not in the queue, and fires in any case.
        let timer = Timer(timeInterval: 5, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.reply() } }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        return .terminateLater
    }

    private var replied = false

    private func reply() {
        guard !replied else { return }
        replied = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// Quits from anywhere: through the run loop, so that `applicationShouldTerminate` can wait for the models to unload.
    static func quit() {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }
}
