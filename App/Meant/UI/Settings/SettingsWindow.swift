import AppKit
import SwiftUI

/// The settings window.
///
/// A window of our own instead of the `Settings` scene: without a Dock icon that scene opens unreliably.
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(_ pane: SettingsPane = .ai) {
        let window = window ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        if self.window == nil {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.title = String(localized: "Settings")
            self.window = window
        }
        window.show(SettingsView(pane: pane, settings: .shared, models: .shared, account: .shared), size: SettingsView.size)
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

extension NSWindow {
    /// Content under the transparent title bar too. A hosting view that is the content view itself makes the window taller by the height
    /// of the bar, so it sits inside a plain one.
    func show(_ view: some View, size: CGSize) {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        let content = NSView(frame: host.frame)
        content.addSubview(host)
        contentView = content
        setFrame(NSRect(origin: frame.origin, size: size), display: false)
    }
}
