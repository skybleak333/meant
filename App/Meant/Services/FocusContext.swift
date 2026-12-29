import AppKit
import ApplicationServices
import Darwin
import MeantCore

/// What was on the screen at the moment of the key press: where to insert and which tool to write for.
struct FocusSnapshot {
    var application: NSRunningApplication?
    var bundleID: String?
    var appName: String
    var windowTitle: String?
    var detectedMode: TargetMode
    var reason: String

    static func capture(settings: AppSettings) -> FocusSnapshot {
        let application = NSWorkspace.shared.frontmostApplication
        let bundleID = application?.bundleIdentifier
        let title = application.flatMap { Accessibility.focusedWindowTitle(pid: $0.processIdentifier) }
        let (mode, reason) = ModeDetector.detect(bundleID: bundleID, title: title, pins: settings.appModePins)
        return FocusSnapshot(application: application, bundleID: bundleID, appName: application?.localizedName ?? "",
                             windowTitle: title, detectedMode: mode, reason: reason)
    }
}

/// Detects the tool by the active app. The table of identifiers is in `docs/research/03-prompting-guides.md`, section 8.
enum ModeDetector {
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.github.wez.wezterm", "org.alacritty", "net.kovidgoyal.kitty",
    ]
    static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "ru.yandex.desktop.yandex-browser", "company.thebrowser.Browser",
        "company.thebrowser.dia", "org.mozilla.firefox", "app.zen-browser.zen", "com.microsoft.edgemac", "com.brave.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS", "ai.perplexity.comet",
    ]
    static let apps: [String: TargetMode] = [
        "com.openai.codex": .chatGPT, "com.openai.chat": .chatGPT, "com.google.GeminiMacOS": .gemini,
        "com.todesktop.230313mzl4w4u92": .cursor, "com.exafunction.windsurf": .cursor,
        "com.anthropic.claudefordesktop": .universal,
    ]

    static func detect(bundleID: String?, title: String?, pins: [String: TargetMode]) -> (TargetMode, String) {
        guard let bundleID else { return (.universal, "no app") }
        if let pinned = pins[bundleID] { return (pinned, "pinned in settings") }
        let lowerTitle = title?.lowercased() ?? ""
        if terminals.contains(bundleID) {
            if lowerTitle.contains("claude") || lowerTitle.hasPrefix("✳") { return (.claudeCode, "Claude Code in a terminal") }
            if lowerTitle.contains("codex") { return (.codex, "Codex in a terminal") }
            if lowerTitle.contains("gemini") { return (.gemini, "Gemini CLI in a terminal") }
            let running = RunningTools.names()
            if running.contains("claude") { return (.claudeCode, "Claude Code is running") }
            if running.contains("codex") { return (.codex, "Codex is running") }
            if running.contains("gemini") { return (.gemini, "Gemini CLI is running") }
            return (.universal, "terminal")
        }
        if browsers.contains(bundleID) {
            if lowerTitle.contains("chatgpt") { return (.chatGPT, "ChatGPT tab") }
            if lowerTitle.contains("gemini") || lowerTitle.contains("ai studio") { return (.gemini, "Gemini tab") }
            if lowerTitle.contains("codex") { return (.codex, "Codex tab") }
            if lowerTitle.contains("cursor") { return (.cursor, "Cursor tab") }
            return (.universal, "browser")
        }
        if let mode = apps[bundleID] { return (mode, "app") }
        if bundleID.lowercased().hasPrefix("com.jetbrains.") || bundleID == "com.microsoft.VSCode" || bundleID.hasPrefix("dev.zed.") {
            if lowerTitle.contains("claude") { return (.claudeCode, "editor with Claude Code") }
            return (.universal, "editor")
        }
        return (.universal, "other app")
    }
}

/// Names of the user's running processes: all that matters is whether `claude` or `codex` is running.
enum RunningTools {
    static func names() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var result = Set<String>()
        var buffer = [UInt8](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            let length = Int(proc_name(pid, &buffer, UInt32(buffer.count)))
            if length > 0 { result.insert(String(decoding: buffer.prefix(length), as: UTF8.self)) }
        }
        // ChatGPT.app keeps its own codex processes without a terminal: they do not count.
        return result
    }
}

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }

    /// The selected text of the active field, if the app gives it.
    static func selectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var element: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &element) == .success, let element else { return nil }
        var selection: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &selection) == .success else { return nil }
        return (selection as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
