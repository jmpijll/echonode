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
        guard let selection else { return false }
        // macOS double-click selections often carry a trailing space; that
        // must neither make identical text look different nor reach the
        // dictionary, where `PhraseReplacer` would eat the following space.
        let trimmedSelection = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedResult = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isShortPhrase(trimmedSelection), isShortPhrase(trimmedResult) else { return false }
        return trimmedSelection.lowercased() != trimmedResult.lowercased()
    }

    private static func isShortPhrase(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxCharacters else { return false }
        // Newlines and tabs separate words just as spaces do.
        return trimmed.split(whereSeparator: \.isWhitespace).count <= maxWords
    }
}
