import Foundation

/// Resolves spoken self-corrections ("no wait, I mean…") by keeping only
/// what follows the last correction cue phrase. Language-aware (M12,
/// extended M21): each language has its own natural correction cues, not
/// literal translations of the English ones.
///
/// Deliberately excludes ambiguous discourse words like "actually"/"eigenlijk"
/// that frequently appear mid-sentence without signaling a correction — a
/// false positive there would silently truncate a real sentence, which is
/// worse than leaving an unresolved correction untouched. Every cue here is
/// a multi-word phrase for exactly that reason.
nonisolated enum SelfCorrectionResolver {
    private static let englishCuePhrases = ["scratch that", "let me rephrase", "sorry i mean", "no wait", "i mean", "or rather"]
    private static let dutchCuePhrases = [
        "nee wacht", "ik bedoel", "of eigenlijk", "beter gezegd", "sorry ik bedoel", "anders gezegd"
    ]
    private static let germanCuePhrases = [
        "nein warte", "ich meine", "oder eigentlich", "besser gesagt", "entschuldigung ich meine", "anders gesagt"
    ]
    private static let frenchCuePhrases = [
        "non attends", "je veux dire", "ou plutôt", "pardon je veux dire", "autrement dit"
    ]
    private static let spanishCuePhrases = [
        "no espera", "quiero decir", "o mejor dicho", "perdón quiero decir", "dicho de otro modo"
    ]

    private static let englishRegex = makeRegex(englishCuePhrases)
    private static let dutchRegex = makeRegex(dutchCuePhrases)
    private static let germanRegex = makeRegex(germanCuePhrases)
    private static let frenchRegex = makeRegex(frenchCuePhrases)
    private static let spanishRegex = makeRegex(spanishCuePhrases)
    private static let combinedRegex = makeRegex(englishCuePhrases + dutchCuePhrases)

    static func resolve(_ text: String, language: EnhancementLanguage) -> String {
        guard let regex = regex(for: language) else { return text }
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

    private static func makeRegex(_ phrases: [String]) -> NSRegularExpression {
        let escaped = phrases.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "\\b(?:\(escaped))\\b"
        // The pattern is built from a fixed phrase list, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }
}
