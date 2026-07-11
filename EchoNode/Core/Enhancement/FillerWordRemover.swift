import Foundation

/// Strips a conservative set of pure filler words ("um", "uh", …) that are
/// almost never meaningful on their own — unlike "like" or "you know",
/// which are too ambiguous to remove with a word-list rule and are left to
/// the AI polish pass (M6) instead.
nonisolated enum FillerWordRemover {
    private static let fillerWords = ["umm", "um", "uhh", "uh", "erm", "hmm"]

    private static let regex: NSRegularExpression = {
        let escaped = fillerWords.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // Also consumes a trailing comma so "um, so" doesn't leave a stray comma behind.
        let pattern = "\\b(?:\(escaped))\\b,?\\s*"
        // The pattern is built from a fixed word list, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    static func remove(from text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}
