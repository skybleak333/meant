import AppKit
import MeantCore
import MeantSpeech
import SwiftUI

/// Interface states chosen by launch arguments: for screenshots and design checks without a real dictation.
/// `--demo panel-listening|panel-composing|panel-review|panel-review-goal|panel-review-problem|panel-failed|menu|onboarding[-permissions|-ai|-trial]|settings-<pane>|paste|dictate`
/// `--appearance light|dark`, `--connected`, `--key <text>`, `--snapshot <path>`, `--film <seconds>`
enum Demo {
    private static var demoPanel: NSPanel?
    static let isOn = argument("--demo") != nil
    /// One still picture: animations show their end.
    static let isPicture = argument("--snapshot") != nil && argument("--film") == nil
    /// `--key <text>`: as if it had been pasted into the field. Nothing is sent.
    static var keyEntry: String { argument("--key") ?? "" }

    static var appearanceOverride: NSAppearance? {
        guard let value = argument("--appearance") else { return nil }
        return NSAppearance(named: value == "dark" ? .darkAqua : .aqua)
    }

    /// Returns `true` when the demo mode is on.
    static func run() -> Bool {
        guard let scene = argument("--demo") else { return false }
        if ProcessInfo.processInfo.environment["MEANT_BACKDROP"] != nil { showBackdrop() }
        if scene != "dictate" { DictationController.shared.demo(scene) }
        // Pictures must not show anybody's key.
        if scene != "dictate" { AIAccount.shared.pretend(connected: CommandLine.arguments.contains("--connected")) }
        switch scene {
        case let name where name.hasPrefix("onboarding"):
            let steps: [String: OnboardingView.Step] = ["onboarding-permissions": .permissions, "onboarding-ai": .ai, "onboarding-trial": .trial]
            AppDelegate.shared?.showOnboarding(from: steps[name] ?? .story)
        case "menu":
            // The same content as in the menu bar window: for a picture while a full-screen app hides the menu bar.
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 304, height: 600), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            let view = MenuContentView(controller: .shared, settings: .shared, history: .shared)
                .background(.regularMaterial, in: .rect(cornerRadius: 22))
            let host = NSHostingView(rootView: view)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView = host
            let fitting = host.fittingSize
            panel.setContentSize(fitting.height > 100 ? fitting : NSSize(width: 304, height: 620))
            panel.center()
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.level = .floating
            panel.hidesOnDeactivate = false
            demoPanel = panel
            panel.orderFrontRegardless()
        case "dictate":
            // `--demo dictate --audio a.wav [--add b.wav] [--pause 0.9]`: the real way from sound to task, printed to the standard output.
            // The pause is the silence between the last word and the stop.
            Task {
                let engines = EngineHost.shared
                if ProcessInfo.processInfo.environment["MEANT_WARM"] != nil { engines.prewarm(); try? await Task.sleep(for: .seconds(12)) }
                guard let path = argument("--audio"), let samples = try? AudioFile.load(URL(fileURLWithPath: path)) else { return AppDelegate.quit() }
                let result = await DictationController.shared.dictate(samples, stopAfter: .seconds(argument("--pause").flatMap(Double.init) ?? 0.9))
                print("WAIT \(result.wait)\n\(result.text)")
                if let path = argument("--add"), let samples = try? AudioFile.load(URL(fileURLWithPath: path)) {
                    let added = await DictationController.shared.dictate(samples, stopAfter: .seconds(0.9), adding: true)
                    print("ADDED, WAIT \(added.wait)\n\(added.text)")
                    DictationController.shared.undoAddition()
                    print("UNDONE\n\(DictationController.shared.current?.text ?? "-")")
                }
                fflush(stdout)
                AppDelegate.quit()
            }
        case "paste":
            // Checks insertion into a real app: after a delay takes the active window, detects the format and inserts the text
            // from MEANT_PASTE_TEXT with the same code as after a dictation. Return is never pressed.
            let environment = ProcessInfo.processInfo.environment
            let text = environment["MEANT_PASTE_TEXT"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
            let delay = Double(environment["MEANT_PASTE_DELAY"] ?? "4") ?? 4
            Task {
                try? await Task.sleep(for: .seconds(delay))
                let snapshot = FocusSnapshot.capture(settings: .shared)
                let mode = environment["MEANT_PASTE_MODE"].flatMap(TargetMode.init(rawValue:)) ?? snapshot.detectedMode
                EventLog.write("focus app=\(snapshot.bundleID ?? "-") title=\(snapshot.windowTitle ?? "-") detected=\(snapshot.detectedMode.rawValue) reason=\(snapshot.reason)")
                let outcome = await PasteService.paste(text, into: snapshot.application, mode: mode)
                EventLog.write("demo-paste outcome=\(outcome) mode=\(mode.rawValue) chars=\(text.count)")
                try? await Task.sleep(for: .seconds(1))
                AppDelegate.quit()
            }
        case "settings": SettingsWindow.shared.show()
        case let name where name.hasPrefix("settings-"):
            SettingsWindow.shared.show(SettingsPane(rawValue: String(name.dropFirst("settings-".count))) ?? .ai)
        default: break
        }
        if let path = argument("--snapshot") { snapshot(to: path) }
        return true
    }

    /// Saves the app's own windows as pictures and quits. An app may capture its own windows without the screen recording permission.
    private static func snapshot(to path: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
        // The SDK hides this function in favour of ScreenCaptureKit, which asks for the permission even for one's own window.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        if let seconds = argument("--film").flatMap(Double.init) { return film(to: path, seconds: seconds, capture: { capture(.null, 1 << 3, $0, 1 << 4 | 1 << 0)?.takeRetainedValue() }) }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            for (index, window) in NSApp.windows.filter({ $0.isVisible && $0.title != "Backdrop" && $0.frame.width > 100 }).enumerated() {
                let onlyThisWindow: UInt32 = 1 << 3, bestResolutionWithoutFrame: UInt32 = 1 << 3 | 1 << 0
                guard let image = capture(.null, onlyThisWindow, CGWindowID(window.windowNumber), bestResolutionWithoutFrame)?.takeRetainedValue() else {
                    EventLog.write("snapshot failed window=\(window.title)")
                    continue
                }
                let bitmap = NSBitmapImageRep(cgImage: image.cropping(to: visiblePart(of: image)) ?? image)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(path)-\(index + 1).png"))
            }
            AppDelegate.quit()
        }
    }

    /// The dictation panel lives in a transparent window as large as the screen: only what can be seen goes into the picture.
    private static func visiblePart(of image: CGImage) -> CGRect {
        let (width, height) = (image.width, image.height)
        var alpha = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &alpha, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return CGRect(x: 0, y: 0, width: width, height: height) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rows = (0..<height).filter { y in alpha[y * width..<(y + 1) * width].contains { $0 > 2 } }
        let columns = (0..<width).filter { x in rows.contains { alpha[$0 * width + x] > 2 } }
        guard let top = rows.first, let bottom = rows.last, let left = columns.first, let right = columns.last else { return .zero }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// Many pictures in a row, to look at motion: `--film <seconds>`.
    private static func film(to path: String, seconds: Double, capture: @escaping (CGWindowID) -> CGImage?) {
        Task {
            try? await Task.sleep(for: .seconds(0.4))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title != "Backdrop" && $0.frame.width > 100 }) else { return AppDelegate.quit() }
            var frames: [(Double, CGImage)] = []
            let started = ContinuousClock.now
            while case let at = (ContinuousClock.now - started).seconds, at < seconds {
                if let image = capture(CGWindowID(window.windowNumber)) { frames.append((at, image)) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            for (at, image) in frames {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: String(format: "%@-%06.3f.png", path, at)))
            }
            AppDelegate.quit()
        }
    }

    /// A neutral backdrop under the window: pictures must not show somebody's screen.
    private static func showBackdrop() {
        guard let screen = NSScreen.main else { return }
        let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Backdrop"
        window.hidesOnDeactivate = false
        window.level = .floating
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let dark = argument("--appearance") != "light"
        let colors: [Color] = dark
            ? [Color(red: 0.07, green: 0.08, blue: 0.16), Color(red: 0.20, green: 0.13, blue: 0.34), Color(red: 0.05, green: 0.15, blue: 0.24)]
            : [Color(red: 0.86, green: 0.90, blue: 0.98), Color(red: 0.95, green: 0.88, blue: 0.93), Color(red: 0.84, green: 0.94, blue: 0.95)]
        window.contentView = NSHostingView(rootView: LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        backdrop = window
    }

    private static var backdrop: NSPanel?

    private static func argument(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static let sampleSource = "So, um, we have a Laravel app with a RabbitMQ queue. When the worker crashes it should retry three times, no wait, five times, with exponential backoff from ten seconds. Don't touch the docker-compose file, someone else is working there. Tests are in PHPUnit. And logs go to Sentry, not to a file."
    static let sampleTask = """
    Set up retries for the queue worker in our Laravel app with RabbitMQ: 5 attempts with exponential backoff starting at 10 seconds. Tests are in PHPUnit, logs go to Sentry, not to a file.
    Don’t touch docker-compose, someone else is working there.
    """
    static let sampleHistory = [("Set up retries for the queue worker: 5 attempts with exponential backoff", TargetMode.claudeCode),
                                ("Explain the difference between REST and GraphQL for a small app", .chatGPT), ("Fix the typo in the title of the contacts page", .cursor)]
        .map { HistoryItem(source: $0.0, sourceKind: .speech, result: $0.0, mode: $0.1, appName: "", seconds: 1) }
    static let sampleGoal = "/goal Done when the queue worker in our Laravel app retries a failed job 5 times with exponential backoff starting at 10 seconds. The queue is RabbitMQ, the tests are in PHPUnit. Logs go to Sentry, not to a file. Don’t touch docker-compose, someone else is working there."
}
