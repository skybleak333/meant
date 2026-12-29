// Presses a key with a system event: `keypress <keycode> [option|shift|command|control ...]`.
import CoreGraphics
import Foundation
let code = CGKeyCode(CommandLine.arguments[1])!
var flags = CGEventFlags()
for name in CommandLine.arguments.dropFirst(2) {
    switch name {
    case "option", "option-down": flags.insert(.maskAlternate)
    case "shift": flags.insert(.maskShift)
    case "command": flags.insert(.maskCommand)
    case "control": flags.insert(.maskControl)
    default: break
    }
}
let source = CGEventSource(stateID: .hidSystemState)
// Pressing and releasing a modifier separately: for checking push-to-talk.
if CommandLine.arguments.count > 2, CommandLine.arguments[2].hasSuffix("-down") || CommandLine.arguments[2].hasSuffix("-up") {
    let down = CommandLine.arguments[2].hasSuffix("-down")
    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
    event.type = .flagsChanged
    event.flags = down ? .maskAlternate : []
    event.post(tap: .cghidEventTap)
    // The event is sent asynchronously: if the process exits at once, it is sometimes lost and the key stays "pressed".
    usleep(60_000)
    exit(0)
}
let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)!
let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)!
down.flags = flags
up.flags = flags
down.post(tap: .cghidEventTap)
usleep(40_000)
up.post(tap: .cghidEventTap)
usleep(20_000)
// A key event with the ⌘ flag leaves ⌘ "pressed" for the whole system until the modifiers change.
let release = CGEvent(source: source)!
release.type = .flagsChanged
release.flags = []
release.post(tap: .cghidEventTap)
usleep(20_000)
