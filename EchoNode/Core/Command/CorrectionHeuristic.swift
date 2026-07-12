import Foundation

/// Decides whether a Command Mode rewrite looks like a personal-dictionary
/// correction ("select the misheard word, say the right one") worth
/// auto-learning, as opposed to a general rewrite ("make this more formal").
///
/// Deliberately conservative: both the original selection and the result
/// must be short (a name or term, not a sentence), and they must differ.
/// A short rewrite could still be a one-off stylistic choice rather than a
/// correction — auto-learned entries land in the personal dictionary
/// (Settings → Dictionary) exactly like manual ones, so a wrong guess is
/// visible and one click to remove, not a silent, unrecoverable mistake.
nonisolated enum CorrectionHeuristic {
    private static let maxWords = 3
    private static let maxCharacters = 30

    static func isLikelyCorrection(selection: String?, result: String) -> Bool {
        guard let selection, isShortPhrase(selection), isShortPhrase(result) else { return false }
        return selection.lowercased() != result.lowercased()
    }

    private static func isShortPhrase(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxCharacters else { return false }
        return trimmed.split(separator: " ").count <= maxWords
    }
}
