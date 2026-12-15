import Foundation

public struct ParsedCapture: Equatable, Sendable {
    public let kind: InboxKind
    public let text: String
    public let isDone: Bool

    public init(kind: InboxKind, text: String, isDone: Bool = false) {
        self.kind = kind
        self.text = text
        self.isDone = isDone
    }
}

public enum CaptureParser {
    /// Detects whether raw text implies a todo via natural lightweight prefixes:
    /// `[] `, `[ ] `, `[x] `, `- [ ] `, `- `, `todo: `, `/todo `
    public static func detectsTodoPrefix(_ raw: String) -> Bool {
        let leadingTrimmed = dropLeadingWhitespace(raw)
        return matchTodoPrefix(leadingTrimmed) != nil
    }

    /// Parses user input into a clean Note or Todo. Returns nil when the resulting body is empty.
    /// When `lockedKind` is set (e.g., while viewing the Tasks-only or Notes-only filter tab),
    /// the resulting item is strictly locked to that kind.
    public static func parse(
        _ raw: String,
        forceTodo: Bool = false,
        lockedKind: InboxKind? = nil
    ) -> ParsedCapture? {
        let leadingTrimmed = dropLeadingWhitespace(raw)
        let trimmed = leadingTrimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if lockedKind == .note {
            return ParsedCapture(kind: .note, text: trimmed, isDone: false)
        }

        if let match = matchTodoPrefix(leadingTrimmed) {
            let body = match.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            return ParsedCapture(kind: .todo, text: body, isDone: match.isDone)
        }

        let resolvedKind: InboxKind = lockedKind ?? (forceTodo ? .todo : .note)
        return ParsedCapture(
            kind: resolvedKind,
            text: trimmed,
            isDone: false
        )
    }

    private static func dropLeadingWhitespace(_ text: String) -> String {
        String(text.drop(while: { $0.isWhitespace }))
    }

    private struct PrefixMatch {
        let body: String
        let isDone: Bool
    }

    private static func matchTodoPrefix(_ text: String) -> PrefixMatch? {
        let patterns: [(String, Bool)] = [
            ("^[\\-\\*]\\s*\\[[xX]\\]\\s*", true),
            ("^[\\-\\*]\\s*\\[\\s*\\]\\s*", false),
            ("^\\[[xX]\\]\\s*", true),
            ("^\\[\\s*\\]\\s*", false),
            ("^/todo\\s+", false),
            ("^todo:\\s*", false),
            ("^-\\s+", false)
        ]

        for (pattern, isDone) in patterns {
            guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
                continue
            }
            let remainder = String(text[range.upperBound...])
            return PrefixMatch(body: remainder, isDone: isDone)
        }

        return nil
    }
}
