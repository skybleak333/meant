import AppKit
import SwiftUI

/// A panel that takes the keyboard but does not make Meant the active app, like Spotlight.
/// So when it closes, the focus returns by itself to the field where the user was, and the task is inserted there.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Where the panel is on the screen. It keeps to one edge and grows away from it: from the bottom up, or from the top down
/// when the user has put it in the upper half.
struct PanelSpot: Codable, Equatable {
    /// The middle of the panel, as a share of the width of the screen.
    var x = 0.5
    /// From the edge of the screen to the edge of the panel, in points.
    var edge = 44.0
    var growsDown = false

    /// The spot after a drag: the panel stays where it was let go, only pushed back if it sticks out of the screen.
    func moved(by drag: CGSize, panel: CGSize, in space: CGSize, margin: CGFloat = 8) -> PanelSpot {
        let top = (growsDown ? edge : space.height - edge - panel.height) + drag.height
        let safeTop = min(max(margin, top), max(margin, space.height - panel.height - margin))
        let half = panel.width / 2 + margin
        let middle = min(max(half, x * space.width + drag.width), max(half, space.width - half))
        let growsDown = safeTop + panel.height / 2 < space.height / 2
        return PanelSpot(x: middle / space.width, edge: growsDown ? safeTop : space.height - safeTop - panel.height, growsDown: growsDown)
    }
}

final class PanelController: NSObject {
    static let shared = PanelController()
    static let width: CGFloat = 640
    /// Transparent and as large as the screen: the panel moves and grows inside it. A window that follows the text or the pointer lags behind them.
    private var panel: KeyablePanel?

    private override init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
            panel.setFrame(screen.visibleFrame, display: true)
            panel.alphaValue = 0
            // This is a background app that is never activated, so the window is brought forward by force.
            panel.orderFrontRegardless()
            panel.makeKey()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        } else {
            panel.makeKey()
        }
    }

    /// The keyboard belongs to the panel, not to its text field: macOS focuses the field with everything in it selected, and one letter
    /// typed by accident would erase the task.
    func releaseText() { DispatchQueue.main.async { self.panel?.makeFirstResponder(nil) } }

    func close(animated: Bool = true) {
        guard let panel, panel.isVisible else { return }
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    /// Whose windows a click would reach at these points of the screen: the transparent part must let it through.
    func demoClicks(at points: [CGPoint]) -> [Bool] {
        points.map { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: 0) == panel?.windowNumber }
    }

    /// Drags the panel like a person would, for a film of it: the pointer itself stays where it is.
    func demoDrag(from start: CGPoint, to end: CGPoint) async {
        guard let panel else { return }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
        }
        send(.leftMouseDown, start)
        for step in 1...40 {
            let part = Double(step) / 40
            send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
            try? await Task.sleep(for: .milliseconds(16))
        }
        send(.leftMouseUp, end)
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.title = "Meant"
        let host = NSHostingView(rootView: PanelStage(controller: .shared, settings: .shared))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }
}
