import Foundation

/// Resolves spoken self-corrections ("no wait, I mean…") by keeping only
/// what follows the last correction cue phrase.
///
/// Deliberately excludes ambiguous discourse words like "actually" that
/// frequently appear mid-sentence without signaling a correction — a false
/// positive there would silently truncate a real sentence, which is worse
/// than leaving an unresolved correction untouched.
nonisolated enum SelfCorrectionResolver {
    private static let cuePhrases = ["scratch that", "let me rephrase", "sorry i mean", "no wait", "i mean", "or rather"]

    private static let regex: NSRegularExpression = {
        let escaped = cuePhrases.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "\\b(?:\(escaped))\\b"
        // The pattern is built from a fixed phrase list, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    static func resolve(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        guard let lastMatch = regex.matches(in: text, range: range).last,
              let matchRange = Range(lastMatch.range, in: text)
        else {
            return text
        }

        let trimSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let remainder = text[matchRange.upperBound...].trimmingCharacters(in: trimSet)
        // Fail safe: a cue phrase with nothing meaningful after it (e.g. it
        // was the last thing said) is more likely a false positive than an
        // intentional "correct to nothing" — leave the text untouched.
        return remainder.isEmpty ? text : remainder
    }
}
