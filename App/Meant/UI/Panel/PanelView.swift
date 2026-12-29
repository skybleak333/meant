import MeantCore
import MeantSpeech
import SwiftUI

/// The whole screen with the panel somewhere in it. Dragging any free place of the panel moves it, and the place is remembered.
struct PanelStage: View {
    let controller: DictationController
    @Bindable var settings: AppSettings
    @State private var size = CGSize(width: PanelController.width, height: 56)
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { space in
            let spot = settings.panelSpot
            PanelView(controller: controller, room: space.size.height - spot.edge)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($drag) { value, drag, _ in drag = value.translation }
                    .onEnded { value in
                        // The same place in other words, so nothing jumps. A panel let go outside the screen slides back in.
                        let free = spot.moved(by: value.translation, panel: size, in: space.size, margin: -10_000)
                        let kept = spot.moved(by: value.translation, panel: size, in: space.size)
                        settings.panelSpot = free
                        if kept != free { withAnimation(.smooth(duration: 0.3)) { settings.panelSpot = kept } }
                    })
                .padding(spot.growsDown ? .top : .bottom, spot.edge)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: spot.growsDown ? .top : .bottom)
                .offset(x: (spot.x - 0.5) * space.size.width + drag.width, y: drag.height)
        }
        .ignoresSafeArea()
    }
}

/// The dictation panel: one text and one row of controls.
///
/// It starts as a thin strip with the voice wave, grows when the first words arrive, and ends as the finished task.
/// The left control always closes, the right one always moves forward: stop, then insert.
struct PanelView: View {
    let controller: DictationController
    /// How far the panel can grow before it meets the other edge of the screen.
    let room: CGFloat
    @State private var showsSource = false

    static let radius: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
            PanelBar(controller: controller, showsSource: $showsSource)
        }
        .frame(width: isStrip ? 340 : PanelController.width)
        // A light tint under the glass keeps the text readable on any background.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.75), in: .rect(cornerRadius: Self.radius))
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius))
        .contentShape(.rect(cornerRadius: Self.radius))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 8)
        .animation(.smooth(duration: 0.28), value: controller.phase)
        .animation(.smooth(duration: 0.28), value: isStrip)
        .animation(.smooth(duration: 0.22), value: showsSource)
        .onChange(of: controller.phase) { _, phase in
            if phase == .listening { showsSource = false }
        }
    }

    /// Nothing to read yet: only the wave.
    private var isStrip: Bool {
        switch controller.phase {
        case .listening, .processing(.transcribing): controller.live.isEmpty && !controller.isAdding
        case .finished, .idle: true
        default: false
        }
    }

    @ViewBuilder private var content: some View {
        switch controller.phase {
        case .listening, .processing:
            if controller.isAdding {
                AdditionView(task: controller.current?.text ?? "", live: spoken, waits: controller.phase == .processing(.composing), limit: room - 130)
            } else if !isStrip {
                FlowingText(text: running.text, limit: min(260, room - 130)).opacity(running.waits ? 0.5 : 1).padding(PanelText.insets)
            }
        case .review:
            ReviewView(controller: controller, showsSource: showsSource, lines: max(4, Int((room - 220) / 25))).transition(.opacity)
        case .failed, .finished, .idle:
            EmptyView()
        }
    }

    private var spoken: String {
        let live = controller.live
        return live.confirmed + (live.confirmed.isEmpty || live.tentative.isEmpty ? "" : " ") + live.tentative
    }

    /// The speech as it is spoken, then the task as it is written. The speech steps back while the first words of the task are on their way.
    private var running: (text: String, waits: Bool) {
        if controller.phase == .listening || controller.phase == .processing(.transcribing) { return (spoken, false) }
        return controller.liveDraft.isEmpty ? (controller.current?.source ?? "", true) : (controller.liveDraft, false)
    }
}

// MARK: - Text

/// The task stays in sight while the user says what to add or change: they are answering what they read.
private struct AdditionView: View {
    let task: String
    let live: String
    let waits: Bool
    let limit: CGFloat
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                Text(verbatim: task)
                    .font(PanelText.font)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(height, 24), limit - 150))
            .opacity(0.55)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 15)).foregroundStyle(Color.accentColor).padding(.top, 2)
                if live.isEmpty {
                    Text("What should be added or changed?").font(PanelText.font).foregroundStyle(.secondary)
                } else {
                    FlowingText(text: live, limit: 98)
                }
            }
            .opacity(waits ? 0.5 : 1)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.10), in: .rect(cornerRadius: 14))
        }
        .padding(PanelText.insets)
    }
}

private enum PanelText {
    /// With the usual line height: a text field takes no other, and nothing may jump when it takes the place of the text that arrived.
    static let font = Font.system(size: 17)
    static let insets = EdgeInsets(top: 20, leading: 24, bottom: 6, trailing: 24)
}

/// Text that arrives word by word. The words appear at once, and only the place they take is animated: the panel grows line by line,
/// then the lines slide up under the top edge. Animating the text itself makes all of it fade and come back with every new word.
struct FlowingText: View {
    let text: String
    let limit: CGFloat
    @State private var full: CGFloat = 0
    /// The panel does not shrink while words are coming: a corrected ending may take a line less for a moment.
    @State private var tallest: CGFloat = 0

    var body: some View {
        let height = min(max(full, tallest), limit), hidden = max(0, full - limit)
        Text(verbatim: text)
            .font(PanelText.font)
            .transaction { $0.animation = nil }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                // The first line comes together with the panel itself.
                withAnimation(full == 0 ? nil : .smooth(duration: 0.3)) { (full, tallest) = (new, max(tallest, new)) }
            }
            .offset(y: -hidden)
            .frame(height: height, alignment: .top)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(hidden > 0 ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 26)
                    Color.black
                }
            }
    }
}

/// The finished task, editable in place. The original speech is one click away.
struct ReviewView: View {
    let controller: DictationController
    let showsSource: Bool
    let lines: Int

    var body: some View {
        if let result = controller.current {
            VStack(alignment: .leading, spacing: 12) {
                TextField("", text: Binding(get: { controller.current?.text ?? "" }, set: { controller.updateText($0) }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...(showsSource ? max(3, lines - 6) : lines))
                    .font(PanelText.font)
                    .accessibilityLabel("Task")
                if let limit = result.mode.hardLimit, TextLength.count(result.text) > limit {
                    NoticeLine(symbol: "ruler", color: .red, text: Text("\(TextLength.count(result.text) - limit) characters over the \(limit) limit"))
                }
                if let problem = result.problem {
                    HStack(alignment: .firstTextBaseline) {
                        NoticeLine(symbol: "exclamationmark.triangle.fill", color: .orange, text: Text(verbatim: problem))
                        Spacer(minLength: 8)
                        Button("Try again", action: controller.tryAgain).buttonStyle(.glass).controlSize(.small)
                    }
                }
                if let question = result.rewrite?.question {
                    QuestionView(question: question) { controller.answer($0, to: question) }.id(result.id)
                }
                if showsSource { source(result) }
            }
            .padding(PanelText.insets)
            .onAppear(perform: PanelController.shared.releaseText)
        }
    }

    private func source(_ result: WorkResult) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("", text: Binding(get: { controller.current?.source ?? "" }, set: { controller.updateSource($0) }), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .accessibilityLabel("What you said")
            if result.sourceEdited {
                Button("Rewrite") { controller.regenerate() }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Build the task again from the edited speech (⌘R)")
            } else {
                Button("Insert as said") { controller.insertSource() }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    .help("Insert your words without rewriting (⌥⌘↩)")
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .padding(12)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 12))
    }
}

/// The AI asks about a word it could not make out. Inserting the task without an answer stays possible.
private struct QuestionView: View {
    let question: Question
    let answer: (String) -> Void
    @State private var ownAnswer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(.blue)
                Text(verbatim: question.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 14))
            HStack(spacing: 8) {
                ForEach(question.options, id: \.self) { option in
                    Button(option) { answer(option) }.lineLimit(1)
                }
                TextField("Your answer", text: $ownAnswer)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 90)
                    .onSubmit { answer(ownAnswer) }
            }
            .font(.system(size: 13))
            .buttonStyle(.glass)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.08), in: .rect(cornerRadius: 12))
    }
}

private struct NoticeLine: View {
    let symbol: String
    let color: Color
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(color)
            text.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
    }
}

// MARK: - Controls

struct PanelBar: View {
    let controller: DictationController
    @Binding var showsSource: Bool

    var body: some View {
        HStack(spacing: 10) {
            RoundButton(symbol: "xmark", label: controller.isAdding ? "Back to the task" : "Close", action: controller.cancel)
                .help(controller.isAdding ? "Back to the task (Esc)" : "Close (Esc)")
            middle
        }
        .frame(minHeight: 32)
        .padding(12)
        .background(shortcuts)
    }

    @ViewBuilder private var middle: some View {
        switch controller.phase {
        case .listening:
            VoiceWave(levels: controller.levelSnapshot)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
            if let since = controller.listeningSince {
                Text(since, style: .timer)
                    .font(.system(size: 13)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            RoundButton(symbol: "checkmark", label: "Done", prominent: true, action: controller.stop)
                .help("Done (↩)")
        case .processing(let stage):
            Text(stage.title).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            ProgressView().controlSize(.small).padding(.trailing, 8)
        case .review:
            ModeMenu(controller: controller)
            Spacer()
            if !controller.earlier.isEmpty {
                RoundButton(symbol: "arrow.uturn.backward", label: "As it was before the addition", action: controller.undoAddition)
                    .help("As it was before the addition")
            }
            RoundButton(symbol: "quote.opening", label: "What you said", selected: showsSource) { showsSource.toggle() }
                .keyboardShortcut("s", modifiers: .command)
                .help("What you said (⌘S)")
            Button(action: controller.add) { Label("Add", systemImage: "mic.badge.plus").padding(.horizontal, 2) }
                .buttonStyle(.glass)
                .controlSize(.large)
                .keyboardShortcut("d", modifiers: .command)
                .help("Say what to add or change (⌘D). Or hold the dictation key while you speak")
            Button(action: controller.insertTask) {
                Label("Insert", systemImage: "return").labelStyle(TrailingIcon()).padding(.horizontal, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .help(insertHelp)
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        case .finished(let message):
            Image(systemName: "checkmark").foregroundStyle(.secondary)
            Text(message).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        case .idle:
            Spacer()
        }
    }

    private var insertHelp: Text {
        let app = controller.current?.appName ?? ""
        return app.isEmpty ? Text("Insert (↩)") : Text("Insert into \(app) (↩)")
    }

    /// Return moves forward and Esc closes, wherever the focus is.
    @ViewBuilder private var shortcuts: some View {
        Group {
            Button("", action: controller.advance).keyboardShortcut(.defaultAction)
            Button("", action: controller.cancel).keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.font(.system(size: 11, weight: .semibold)).opacity(0.7)
        }
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var prominent = false
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(selected ? 1 : 0.7)))
                .frame(width: 32, height: 32)
                .background(fill, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
    }

    private var fill: AnyShapeStyle {
        prominent ? AnyShapeStyle(Color.accentColor.opacity(hovering ? 0.85 : 1)) : AnyShapeStyle(.primary.opacity(selected ? 0.14 : hovering ? 0.1 : 0.05))
    }
}

/// Which tool the task is written for. The choice is remembered for the app where you dictate.
struct ModeMenu: View {
    let controller: DictationController

    var body: some View {
        Menu {
            ForEach(TargetMode.allCases) { mode in
                Button {
                    controller.choose(mode)
                } label: {
                    Label(mode.title, systemImage: mode.symbol)
                }
            }
        } label: {
            HStack(spacing: 6) {
                TargetAppIcon(bundleID: controller.targetBundleID)
                Text(controller.mode.title).font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Format for this tool. Remembered for the app you dictate into.")
    }
}

struct TargetAppIcon: View {
    let bundleID: String?

    var body: some View {
        Group {
            if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                AppGlyph(size: 20)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}
