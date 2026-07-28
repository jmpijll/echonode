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
    private static let frenchCuePhrases = [
        "non attends", "je veux dire", "ou plutôt", "pardon je veux dire", "autrement dit"
    ]
    private static let spanishCuePhrases = [
        "no espera", "quiero decir", "o mejor dicho", "perdón quiero decir", "dicho de otro modo"
    ]

    private static let englishRegex = makeRegex(englishCuePhrases)
    private static let dutchRegex = makeRegex(dutchCuePhrases)
    /// German (M21, hardened M48): plain "ich meine" collides with the very
    /// common possessive "meine" ("my") under normal German word order — a
    /// fronted clause element inverts subject and verb so "ich" directly
    /// precedes "meine [noun]" ("dann werde ich meine Hose anziehen" = "then
    /// I'll put on my pants"), which `SelfCorrectionResolver` would silently
    /// truncate. Validated against 39k real Common Voice sentences (M48):
    /// 79% of raw "ich meine" hits were this collision, and every genuine
    /// correction use was clause-initial. Fix: bare "ich meine" only fires
    /// at a real clause boundary (start of text, or right after `.`/`,`).
    /// "nein warte ich meine X" (a natural spoken correction chain, no
    /// punctuation between the two cues) still works because "nein warte"
    /// is extended to optionally swallow a following "ich meine" as part of
    /// the same match — see `docs/M48-LANGUAGE-PARITY-REPORT.md`.
    private static let germanRegex: NSRegularExpression = {
        let pattern =
            "\\bnein warte\\b(?:,?\\s+ich meine\\b)?"
                + "|\\boder eigentlich\\b"
                + "|\\bbesser gesagt\\b"
                + "|\\bentschuldigung ich meine\\b"
                + "|\\banders gesagt\\b"
                + "|(?:^|(?<=[.,]\\s))ich meine\\b"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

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
