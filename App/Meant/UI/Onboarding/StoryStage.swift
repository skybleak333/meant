import SwiftUI

/// What Meant does, without explaining: tangled speech comes in, the words that were taken back are crossed out, a clear task comes out.
struct StoryStage: View {
    private enum Beat { case speaking, crossing, task }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var beat = Beat.speaking
    @State private var spoken = 0

    /// Parts between "~" are dropped.
    private static let speech = String(localized: "~so, um,~ the login button ~like~ does nothing on iPhone, fix it and make it ~red, no wait,~ blue, ~and uh~ don’t touch the tests")
    private static let task = String(localized: "The login button does nothing on iPhone. Fix it and make it blue.\nDon’t touch the tests.")

    private static let words: [(text: String, dropped: Bool)] = speech.split(separator: "~", omittingEmptySubsequences: false).enumerated().flatMap { index, part in
        part.split(separator: " ").map { (String($0), index % 2 == 1) }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22)
                .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.36, blue: 0.98), Color(red: 0.18, green: 0.12, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Wave(active: beat == .speaking && !reduceMotion).frame(height: 22)
                }
                .opacity(beat == .speaking ? 1 : 0.35)
                Text(line)
                    .font(.system(size: 19, weight: .medium))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(beat == .task ? 0.45 : 1)
                paper.opacity(beat == .task ? 1 : 0).offset(y: beat == .task ? 0 : 18)
            }
            .padding(26)
        }
        .frame(height: 316)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.task))
        .task { await play() }
    }

    private var paper: some View {
        Text(verbatim: Self.task)
            .font(.system(size: 15, weight: .medium))
            .lineSpacing(4)
            .foregroundStyle(Color(red: 0.10, green: 0.08, blue: 0.25))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.white.shadow(.drop(color: .black.opacity(0.25), radius: 14, y: 6)), in: .rect(cornerRadius: 14))
    }

    /// Words that have not been said yet are there but invisible, so the lines never move.
    private var line: AttributedString {
        var result = AttributedString()
        for (index, word) in Self.words.enumerated() {
            var part = AttributedString(word.text + " ")
            part.foregroundColor = index < spoken ? .white : .clear
            if word.dropped, beat != .speaking {
                part.strikethroughStyle = .single
                part.foregroundColor = .white.opacity(0.4)
            }
            result += part
        }
        return result
    }

    private func play() async {
        guard !reduceMotion, !Demo.isPicture else { return (beat, spoken) = (.task, Self.words.count) }
        while !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.3)) { (beat, spoken) = (.speaking, 0) }
            await pause(0.5)
            for count in 1...Self.words.count { spoken = count; await pause(0.13) }
            await pause(0.4)
            withAnimation(.easeOut(duration: 0.35)) { beat = .crossing }
            await pause(1)
            withAnimation(.spring(duration: 0.6, bounce: 0.2)) { beat = .task }
            await pause(4.5)
        }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}

private struct Wave: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                for index in 0..<Int(size.width / 5) {
                    let x = Double(index)
                    let level = active ? abs(sin(time * 5 + x * 0.45) * sin(time * 2.3 + x * 0.13)) : 0
                    let height = max(2.5, level * size.height)
                    canvas.fill(Path(roundedRect: CGRect(x: x * 5, y: (size.height - height) / 2, width: 2.5, height: height), cornerRadius: 1.25), with: .color(.white.opacity(0.75)))
                }
            }
        }
    }
}
