import Foundation

/// Strips a conservative set of pure filler words ("um", "uh", …) that are
/// almost never meaningful on their own — unlike "like" or "you know",
/// which are too ambiguous to remove with a word-list rule and are left to
/// the AI polish pass (M6) instead. Language-aware (M12): Dutch has its own
/// distinct filler words, not just translations of the English ones.
nonisolated enum FillerWordRemover {
    private static let englishFillerWords = ["umm", "um", "uhh", "uh", "erm", "hmm"]
    /// "eh"/"euh" are the Dutch equivalents of "uh"; "ehm"/"uhm" mirror "um".
    private static let dutchFillerWords = ["eh", "ehm", "uhm", "euh"]

    private static let englishRegex = makeRegex(englishFillerWords)
    private static let dutchRegex = makeRegex(dutchFillerWords)
    private static let combinedRegex = makeRegex(englishFillerWords + dutchFillerWords)

    static func remove(from text: String, language: EnhancementLanguage) -> String {
        guard let regex = regex(for: language) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    private static func regex(for language: EnhancementLanguage) -> NSRegularExpression? {
        switch language {
        case .english: englishRegex
        case .dutch: dutchRegex
        case .unknown: combinedRegex
        case .other: nil
        }
    }

    private static func makeRegex(_ words: [String]) -> NSRegularExpression {
        let escaped = words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // Also consumes a trailing comma so "um, so" doesn't leave a stray comma behind.
        let pattern = "\\b(?:\(escaped))\\b,?\\s*"
        // The pattern is built from a fixed word list, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }
}
