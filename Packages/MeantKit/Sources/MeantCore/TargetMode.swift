import Foundation

/// The tool the task is written for.
public enum TargetMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case universal
    case claudeCode
    case claudeGoal
    case chatGPT
    case codex
    case gemini
    case cursor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .universal: String(localized: "Any AI tool")
        case .claudeCode: "Claude Code"
        case .claudeGoal: "Claude /goal"
        case .chatGPT: "ChatGPT"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .cursor: "Cursor"
        }
    }

    /// The limit above which the platform refuses the text.
    public var hardLimit: Int? {
        switch self {
        case .claudeGoal: 4_000
        default: nil
        }
    }

    /// The limit of one paste: Claude Code folds a longer one into "[Pasted text]".
    /// Source: code.claude.com/docs/en/terminal-config#paste-large-content
    public var foldLimit: (characters: Int, lines: Int)? {
        switch self {
        case .claudeCode, .claudeGoal: (800, 3)
        default: nil
        }
    }

    /// The command the text has to start with.
    public var commandPrefix: String? {
        self == .claudeGoal ? "/goal " : nil
    }
}

public struct TextLength {
    /// The limit of `/goal` is not described exactly, so the larger of the character count and UTF-16 is used:
    /// UTF-16 is longer for emoji, and the text passes whichever way it is counted.
    public static func count(_ text: String) -> Int { max(text.count, text.utf16.count) }
}
