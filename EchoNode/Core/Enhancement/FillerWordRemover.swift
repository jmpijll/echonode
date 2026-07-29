import Foundation

/// Strips a conservative set of pure filler words ("um", "uh", …) that are
/// almost never meaningful on their own — unlike "like" or "you know",
/// which are too ambiguous to remove with a word-list rule and are left to
/// the AI polish pass (M6) instead. Language-aware (M12, extended M21):
/// each language has its own distinct filler words, not just translations
/// of the English ones.
nonisolated enum FillerWordRemover {
    private static let englishFillerWords = ["umm", "um", "uhh", "uh", "erm", "hmm"]
    /// "eh"/"euh" are the Dutch equivalents of "uh"; "ehm"/"uhm" mirror "um".
    private static let dutchFillerWords = ["eh", "ehm", "uhm", "euh"]
    /// "äh"/"ähm" only — deliberately excludes "um" (a common German
    /// preposition, e.g. "um die Ecke") and bare "ah" (a real interjection
    /// carrying meaning, not a pure filler), the false-positive classes
    /// M21's roadmap entry flagged up front.
    private static let germanFillerWords = ["äh", "ähm"]
    private static let frenchFillerWords = ["euh", "hum"]
    /// "este" (the common filler use of the demonstrative "this") is
    /// deliberately excluded — too ambiguous with the real word, the same
    /// false-positive class as German "um". "eh" is already accepted-risk
    /// elsewhere in this list (the Dutch list above includes it too).
    private static let spanishFillerWords = ["eh", "em"]

    private static let englishRegex = makeRegex(englishFillerWords)
    private static let dutchRegex = makeRegex(dutchFillerWords)
    private static let germanRegex = makeRegex(germanFillerWords)
    private static let frenchRegex = makeRegex(frenchFillerWords)
    private static let spanishRegex = makeRegex(spanishFillerWords)
    private static let combinedRegex = makeRegex(englishFillerWords + dutchFillerWords)

    static func remove(from text: String, language: EnhancementLanguage) -> String {
        guard let regex = regex(for: language) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    /// How many filler words `remove(from:language:)` would strip, without
    /// actually stripping them — M55 (Dictation Coach): the exact same
    /// definition of "filler word" the live cleanup pipeline already uses,
    /// so the stat shown never drifts from what dictation actually
    /// experiences.
    static func count(in text: String, language: EnhancementLanguage) -> Int {
        guard let regex = regex(for: language) else { return 0 }
        let range = NSRange(text.startIndex..., in: text)
        return regex.numberOfMatches(in: text, range: range)
    }

    private static func regex(for language: EnhancementLanguage) -> NSRegularExpression? {
        switch language {
        case .english: englishRegex
        case .dutch: dutchRegex
        case .german: germanRegex
        case .french: frenchRegex
        case .spanish: spanishRegex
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
