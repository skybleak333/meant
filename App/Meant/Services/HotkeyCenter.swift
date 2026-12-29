import AppKit
import Carbon.HIToolbox

enum HotkeyPhase { case pressed, released }

/// Global shortcuts through Carbon: they work in any app and need no permission.
/// Holding a single modifier is caught by an event monitor: that one needs Accessibility access.
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    private var references: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: (HotkeyPhase) -> Void] = [:]
    private var eventHandler: EventHandlerRef?
    private var monitors: [Any] = []
    private var holdTimer: Timer?
    private var holdActive = false
    /// The key is down alone, and it is not clear yet whether this is a tap or a hold.
    private var tapPending = false

    private init() {}

    /// Registers a shortcut. Returns `false` if another app has taken it.
    @discardableResult
    func register(_ shortcut: Shortcut, id: UInt32, handler: @escaping (HotkeyPhase) -> Void) -> Bool {
        installHandlerIfNeeded()
        unregister(id: id)
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D4E_5454), id: id) // 'MNTT'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, hotKeyID, GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        references[id] = reference
        handlers[id] = handler
        return true
    }

    func unregister(id: UInt32) {
        if let reference = references.removeValue(forKey: id) { UnregisterEventHotKey(reference) }
        handlers.removeValue(forKey: id)
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let phase: HotkeyPhase = GetEventKind(event) == UInt32(kEventHotKeyPressed) ? .pressed : .released
            let id = hotKeyID.id
            MainActor.assumeIsolated { HotkeyCenter.shared.handlers[id]?(phase) }
            return noErr
        }, types.count, &types, nil, &eventHandler)
    }

    // MARK: - Push to talk

    /// Watches a single modifier. Recording starts when the key is held longer than `delay` and nothing else is pressed
    /// meanwhile: otherwise it is an ordinary shortcut like ⌥+letter. Released earlier, it is a tap.
    func watchHold(_ key: PushToTalkKey, delay: TimeInterval = 0.28, onTap: @escaping @MainActor () -> Void,
                   onStart: @escaping @MainActor () -> Void, onStop: @escaping @MainActor () -> Void) {
        stopWatchingHold()
        guard let keyCode = key.keyCode else { return }
        let flag = key.flag
        let handle: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            if event.type == .keyDown {
                self.tapPending = false
                self.holdTimer?.invalidate()
                self.holdTimer = nil
                return
            }
            guard event.keyCode == keyCode else {
                self.tapPending = false
                self.holdTimer?.invalidate()
                self.holdTimer = nil
                return
            }
            let down = event.modifierFlags.contains(flag)
            if down {
                let others = event.modifierFlags.intersection([.command, .option, .control, .shift]).subtracting(flag)
                guard others.isEmpty else { return }
                self.holdTimer?.invalidate()
                self.tapPending = true
                self.holdTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        self.tapPending = false
                        self.holdActive = true
                        onStart()
                    }
                }
            } else {
                self.holdTimer?.invalidate()
                self.holdTimer = nil
                if self.holdActive {
                    self.holdActive = false
                    onStop()
                } else if self.tapPending {
                    self.tapPending = false
                    onTap()
                }
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) {
            monitors.append(local)
        }
    }

    func stopWatchingHold() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        holdTimer?.invalidate()
        holdTimer = nil
        holdActive = false
        tapPending = false
    }
}
