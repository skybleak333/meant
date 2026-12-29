import MeantCore
import SwiftUI

extension AIService {
    var color: Color {
        switch self {
        case .anthropic: Color(red: 0.85, green: 0.45, blue: 0.32)
        case .openAI: Color(red: 0.10, green: 0.62, blue: 0.50)
        case .google: Color(red: 0.24, green: 0.50, blue: 0.95)
        case .openRouter: Color(red: 0.40, green: 0.42, blue: 0.50)
        case .custom: Color(red: 0.55, green: 0.42, blue: 0.80)
        }
    }
}

struct ServiceTile: View {
    let service: AIService
    var size: CGFloat = 30

    var body: some View {
        Group {
            if service == .custom { Image(systemName: "server.rack").font(.system(size: size * 0.42, weight: .semibold)) }
            else { Text(verbatim: String(service.title.prefix(1))).font(.system(size: size * 0.52, weight: .bold, design: .rounded)) }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(service.color.gradient, in: .rect(cornerRadius: size * 0.28))
        .accessibilityHidden(true)
    }
}

/// Paste a key, say whose it is, done. Later it shows what is connected.
struct AccountCard: View {
    let account: AIAccount
    @State private var entry: String
    @State private var step: Step

    private enum Step: Equatable { case paste, confirm(AIService), choose, address }

    /// - Parameter entry: something already in the field, for screenshots.
    init(account: AIAccount, entry: String = "") {
        self.account = account
        _entry = State(initialValue: entry)
        _step = State(initialValue: Self.step(for: entry))
    }

    var body: some View {
        Card {
            if account.isConnected { connected } else {
                field
                switch step {
                case .paste: links
                case .confirm(let service): question(service)
                case .choose: choice
                case .address: CustomAddress(key: entry) { account.connect(entry, to: .custom, at: $0); reset() }
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: step)
        .animation(.smooth(duration: 0.25), value: account.status)
        .animation(.smooth(duration: 0.25), value: account.isConnected)
    }

    // MARK: - Entering

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill").foregroundStyle(.secondary)
            SecureField("API key", text: $entry, prompt: Text("Paste your API key"))
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .labelsHidden()
                .onChange(of: entry) { _, value in
                    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean != value { entry = clean } else { step = Self.step(for: clean) }
                }
            if entry.isEmpty {
                PasteButton(payloadType: String.self) { texts in
                    if let text = texts.first { Task { @MainActor in entry = text.trimmingCharacters(in: .whitespacesAndNewlines) } }
                }
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            } else {
                Button { entry = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .frame(minHeight: 30)
    }

    /// A key in the making is not judged yet.
    private static func step(for key: String) -> Step {
        guard key.count >= 16 else { return .paste }
        return AIService.recognize(key).map { .confirm($0) } ?? .choose
    }

    private func question(_ service: AIService) -> some View {
        HStack(spacing: 12) {
            ServiceTile(service: service)
            Text("This is a \(service.title) key, right?").font(.system(size: 14, weight: .medium))
            Spacer(minLength: 8)
            Button("No") { step = .choose }.controlSize(.large)
            Button("Yes") { connect(service) }.controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .padding(.vertical, 3)
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where is this key from?").font(.system(size: 14, weight: .medium))
            Flow {
                ForEach(AIService.allCases) { service in
                    Button { service == .custom ? step = .address : connect(service) } label: {
                        HStack(spacing: 7) { ServiceTile(service: service, size: 20); Text(verbatim: service.title) }.padding(.vertical, 2)
                    }
                    .controlSize(.large)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("No key yet? Get one here:").foregroundStyle(.secondary)
            HStack(spacing: 16) {
                ForEach(AIService.allCases) { service in
                    if let page = service.keyPage { Link(service.title, destination: page) }
                }
                Spacer()
                Button("Ollama or another address") { step = .address }.buttonStyle(.link)
            }
        }
        .font(.system(size: 12.5))
    }

    private func connect(_ service: AIService) {
        account.connect(entry, to: service)
        reset()
    }

    private func reset() { (entry, step) = ("", .paste) }

    // MARK: - Connected

    private var connected: some View {
        HStack(spacing: 12) {
            ServiceTile(service: account.service, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.service.title).font(.system(size: 14.5, weight: .semibold))
                state.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if case .failed = account.status { Button("Try again", action: account.check) }
            Button("Replace") { account.disconnect() }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var state: some View {
        switch account.status {
        case .failed(let message): Text(verbatim: message).foregroundStyle(.red)
        case .checking: Text("Checking the key…").foregroundStyle(.secondary)
        case .ready: HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("Connected")
            Text(verbatim: account.service == .custom ? account.address : account.maskedKey).foregroundStyle(.secondary)
        }
        case .disconnected: Text(verbatim: account.maskedKey).foregroundStyle(.secondary)
        }
    }
}

private struct CustomAddress: View {
    let key: String
    let connect: (String) -> Void
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Any address with the OpenAI API: Ollama and LM Studio on this Mac, Groq, DeepSeek. The key may be empty.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Address", text: $address, prompt: Text(verbatim: "http://127.0.0.1:11434/v1"))
                    .textFieldStyle(.roundedBorder).labelsHidden().onSubmit(submit)
                Button("Connect", action: submit).buttonStyle(.borderedProminent).disabled(AIAccount.url(.custom, address) == nil)
            }
        }
        .padding(.vertical, 3)
    }

    private func submit() { if AIAccount.url(.custom, address) != nil { connect(address) } }
}

/// The models worth choosing from side by side, and everything else in a menu.
struct ModelChoice: View {
    @Bindable var account: AIAccount

    /// Only what this key can use, once it is known.
    private var suggested: [SuggestedModel] {
        account.service.suggestedModels.filter { account.models.isEmpty || account.models.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !suggested.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(suggested) { model in ModelCard(model: model, selected: account.model == model.id) { account.model = model.id } }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            let known = suggested.contains { $0.id == account.model }
            if !account.models.isEmpty {
                HStack(spacing: 6) {
                    Text(suggested.isEmpty ? "Model" : "Another model:").foregroundStyle(.secondary)
                    Menu {
                        ForEach(account.models, id: \.self) { name in Button(name) { account.model = name } }
                    } label: {
                        if known { Text("Choose") } else { Text(verbatim: account.model) }
                    }
                    .fixedSize()
                }
                .font(.system(size: 12.5))
            } else if account.service == .custom {
                TextField("Model", text: $account.model, prompt: Text(verbatim: "qwen3:8b")).textFieldStyle(.roundedBorder)
            }
        }
    }
}

private struct ModelCard: View {
    let model: SuggestedModel
    let selected: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(label).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(model.role == .recommended ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                }
                Text(verbatim: model.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Text(advice).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("≈ \(price) per 1,000 dictations").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.10)) : AnyShapeStyle(.primary.opacity(hovering ? 0.07 : 0.045)), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.06)), lineWidth: selected ? 1.5 : 1) }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var advice: LocalizedStringKey {
        switch model.role {
        case .recommended: "Fast, and enough for dictation"
        case .alternative: "Fast and cheap too"
        case .smarter: "For long, tangled speech"
        case .smartest: "For the hardest cases, slower"
        }
    }

    private var label: LocalizedStringKey {
        switch model.role {
        case .recommended: "Recommended"
        case .alternative: "Alternative"
        case .smarter: "Smarter"
        case .smartest: "The smartest"
        }
    }

    private var price: String { "$" + model.pricePerThousand.formatted(.number.precision(.fractionLength(model.pricePerThousand < 1 ? 2 : 0))) }
}
