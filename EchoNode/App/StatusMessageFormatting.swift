import Foundation

/// Pure truncation rules for text shown in the menu bar's status lines
/// — an unbounded dictated transcript
/// or a raw system error description could otherwise blow up the menu's
/// row height or width.
nonisolated enum StatusMessageFormatting {
    /// The newest non-stale outcome, irrespective of which workflow produced it.
    static func mostRecent(_ outcomes: [(date: Date, text: String)], now: Date = Date()) -> String? {
        outcomes.filter { now.timeIntervalSince($0.date) < 10 * 60 }.max { $0.date < $1.date }?.text
    }

    /// Collapse line breaks and bound the whole menu item, including its label.
    static func menuLine(_ text: String, maxLength: Int = 60) -> String {
        let singleLine = text.components(separatedBy: .newlines).joined(separator: " ")
        guard singleLine.count > maxLength else { return singleLine }
        return singleLine.prefix(maxLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Longest a dictated/generated text preview gets before truncating.
    static func truncatedPreview(_ text: String, maxLength: Int = 60) -> String {
        truncated(text, maxLength: maxLength)
    }

    /// Longest a raw system/engine error description gets before truncating.
    static func truncatedError(_ message: String, maxLength: Int = 160) -> String {
        truncated(message, maxLength: maxLength)
    }

    private static func truncated(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let head = text.prefix(maxLength).trimmingCharacters(in: .whitespacesAndNewlines)
        return head + "…"
    }
}
