import MeantCore
import SwiftUI

extension TargetMode {
    var symbol: String {
        switch self {
        case .universal: "sparkles"
        case .claudeCode: "terminal"
        case .claudeGoal: "flag.checkered"
        case .chatGPT: "bubble.left.and.text.bubble.right"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .gemini: "diamond"
        case .cursor: "cursorarrow.rays"
        }
    }
}

/// A shortcut drawn as small keys.
struct KeyCaps: View {
    let parts: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, part.count > 1 ? 5 : 4)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 4))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: " "))
    }
}
