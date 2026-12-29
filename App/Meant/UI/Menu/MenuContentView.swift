import MeantCore
import SwiftUI

/// The window under the menu bar icon: one main action, two choices, the latest tasks.
struct MenuContentView: View {
    let controller: DictationController
    @Bindable var settings: AppSettings
    let history: HistoryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DictateButton(controller: controller, settings: settings)
                .padding(.bottom, 4)
            if let notice { NoticeRow(symbol: notice.symbol, text: notice.text) }
            if settings.rewriteEnabled, !AIAccount.shared.isConnected {
                MenuRow { SettingsWindow.shared.show(.ai) } content: {
                    Image(systemName: "key.fill").foregroundStyle(.orange).frame(width: 16)
                    Text("Connect your AI to get tasks")
                }
            }
            if let seconds = controller.recoverableSeconds {
                MenuRow(action: controller.recover) {
                    Image(systemName: "arrow.counterclockwise").foregroundStyle(.orange).frame(width: 16)
                    Text("Recover the interrupted dictation, \(Int(seconds)) s")
                }
            }
            OptionRow(title: "Format for") {
                Picker("Format for", selection: $settings.fixedMode) {
                    Text("Current app").tag(TargetMode?.none)
                    Divider()
                    ForEach(TargetMode.allCases) { Text($0.title).tag(Optional($0)) }
                }
            }
            OptionRow(title: "Write in") { LanguagePicker(selection: $settings.outputLanguage) }
            MenuRow(action: controller.processSelection) {
                Text("Rewrite selected text")
                Spacer(minLength: 8)
                KeyCaps(parts: settings.selectionShortcut.parts)
            }
            .disabled(controller.phase.isBusy)
            if !history.items.isEmpty {
                Divider().padding(.horizontal, 10).padding(.vertical, 2)
                ForEach(history.items.prefix(3)) { RecentRow(item: $0, controller: controller) }
            }
            Divider().padding(.horizontal, 10).padding(.vertical, 2)
            HStack(spacing: 0) {
                MenuRow { SettingsWindow.shared.show() } content: { Text("Settings") }
                    .keyboardShortcut(",", modifiers: .command)
                MenuRow { AppDelegate.quit() } content: {
                    Spacer()
                    Text("Quit")
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(width: 320)
    }

    /// Silent while everything is fine.
    private var notice: (symbol: String, text: String)? {
        if case .failed(let message) = controller.phase { return ("exclamationmark.triangle.fill", message) }
        if !EngineHost.shared.speechReady {
            return ("arrow.down.circle.fill", String(localized: "Download the speech model in Settings → Language"))
        }
        return nil
    }
}

/// The main button: start, stop.
private struct DictateButton: View {
    let controller: DictationController
    let settings: AppSettings
    @State private var hovering = false

    private var listening: Bool { controller.phase == .listening }

    var body: some View {
        Button(action: controller.toggle) {
            HStack(spacing: 10) {
                Image(systemName: listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 20)
                    .contentTransition(.symbolEffect(.replace))
                Text(listening ? "Finish" : "Dictate").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                Text(key).font(.system(size: 13)).opacity(0.75)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(listening ? Color.red : Color(red: 0.38, green: 0.31, blue: 0.96), in: .rect(cornerRadius: 14))
            .brightness(hovering ? 0.05 : 0)
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .disabled(controller.phase.isBusy && !listening)
    }

    private var key: String { settings.pushToTalk == .off ? settings.toggleShortcut.display : settings.pushToTalk.short }
}

private struct NoticeRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.orange).frame(width: 16)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

private struct OptionRow<Control: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let control: Control

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer(minLength: 8)
            control
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .fixedSize()
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 30)
    }
}

/// A row that lights up under the pointer, like a menu item.
private struct MenuRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .font(.system(size: 13))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(.primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A recent task: click to copy, or open it again to add something.
private struct RecentRow: View {
    let item: HistoryItem
    let controller: DictationController
    @State private var copied = false
    @State private var hovering = false

    var body: some View {
        MenuRow {
            PasteService.copyToClipboard(item.result)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                copied = false
            }
        } content: {
            Image(systemName: copied ? "checkmark" : item.mode.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .contentTransition(.symbolEffect(.replace))
            if copied { Text("Copied") } else { Text(verbatim: title).padding(.trailing, hovering ? 28 : 0) }
        }
        .help("Copy this task")
        .accessibilityLabel("Copy: \(title)")
        .overlay(alignment: .trailing) {
            Button { controller.reopen(item) } label: {
                Image(systemName: "square.and.pencil").font(.system(size: 13)).frame(width: 30, height: 30).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .opacity(hovering && !copied ? 1 : 0)
            .help("Open it again to add something")
            .accessibilityLabel("Open again: \(title)")
        }
        .onHover { hovering = $0 }
    }

    private var title: String { item.result.split(separator: "\n").first.map(String.init) ?? "" }
}

/// The app icon drawn in code: the same one as in the Dock and Finder.
struct AppGlyph: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.36, blue: 0.98), Color(red: 0.18, green: 0.12, blue: 0.55)],
                                     startPoint: .top, endPoint: .bottom))
            HStack(spacing: size * 0.06) {
                ForEach(Array([0.3, 0.62, 0.42].enumerated()), id: \.offset) { _, height in
                    Capsule().fill(.white).frame(width: size * 0.075, height: size * height)
                }
                VStack(alignment: .leading, spacing: size * 0.07) {
                    ForEach(Array([0.26, 0.2, 0.14].enumerated()), id: \.offset) { _, width in
                        Capsule().fill(.white.opacity(0.92)).frame(width: size * width, height: size * 0.075)
                    }
                }
                .padding(.leading, size * 0.04)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
