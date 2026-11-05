import Foundation
import NaturalLanguage

/// Resolves short, single-sentence corrections ("no wait, I mean…") by keeping
/// what follows the last cue. Longer text stays intact for optional AI cleanup.
/// Each language has its own natural cues rather than literal translations.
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
    /// German: plain "ich meine" collides with the very
    /// common possessive "meine" ("my") under normal German word order — a
    /// fronted clause element inverts subject and verb so "ich" directly
    /// precedes "meine [noun]" ("dann werde ich meine Hose anziehen" = "then
    /// I'll put on my pants"), which `SelfCorrectionResolver` would silently
    /// truncate. Validated against 39k real Common Voice sentences:
    /// 79% of raw "ich meine" hits were this collision, and every genuine
    /// correction use was clause-initial. Fix: bare "ich meine" only fires
    /// at a real clause boundary (start of text, or right after `.`/`,`).
    /// "nein warte ich meine X" (a natural spoken correction chain, no
    /// punctuation between the two cues) still works because "nein warte"
    /// is extended to optionally swallow a following "ich meine" as part of
    /// the same match.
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
        // A correction inside a longer dictation must never erase unrelated
        // completed sentences, or the opening of a long unpunctuated run-on.
        // Leave its scope to polish, or retain the words when polish is off.
        // The old short, single-utterance rule remains unchanged.
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        guard text.split(whereSeparator: \.isWhitespace).count <= 40,
              tokenizer.tokens(for: text.startIndex ..< text.endIndex).count <= 1 else { return text }

        let trimSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let remainder = text[matchRange.upperBound...].trimmingCharacters(in: trimSet)
        // Fail safe: a cue phrase with nothing meaningful after it (e.g. it
        // was the last thing said) is more likely a false positive than an
        // intentional "correct to nothing" — leave the text untouched.
        return remainder.isEmpty ? text : remainder
    }

    /// A chunk boundary must not separate a correction from the sentence it
    /// refers to. Bare apologies are protected here without making them
    /// destructive correction cues in the deterministic rule pipeline.
    static func startsCorrection(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(
            of: #"^(?:sorry|pardon|entschuldigung|perdón)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil {
            return true
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return [englishRegex, dutchRegex, germanRegex, frenchRegex, spanishRegex].contains {
            $0.firstMatch(in: trimmed, range: range)?.range.location == 0
        }
    }

    /// For the Dictation Coach: the word immediately before each correction
    /// cue in `text` — a heuristic, not exact, proxy for "what you actually
    /// corrected." It's right when the corrected word sits right up
    /// against the cue ("the meeting's on Tuesday, no wait, Thursday"
    /// correctly catches "Tuesday"), and wrong when something else (a
    /// unit, a filler word) sits between them ("it's twelve dollars, I
    /// mean fifteen" catches "dollars," not "twelve"). Reuses `resolve`'s
    /// own cue regex — the exact same definition of "correction" the live
    /// cleanup pipeline uses, not a separate one that could drift.
    ///
    /// Chained cues ("no wait, I mean Thursday") are one correction event,
    /// not two — extracting a word before *every* match would catch "wait"
    /// (the tail end of "no wait") as if it were corrected-away content
    /// before the following "I mean."
    /// A second cue is only treated as its own event when something real
    /// (not just whitespace/punctuation) separates it from the previous
    /// one. One word per real event, lowercased for stable aggregation
    /// across many dictations.
    static func correctedWords(in text: String, language: EnhancementLanguage) -> [String] {
        guard let regex = regex(for: language) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        let wordBoundary = CharacterSet.alphanumerics.inverted
        let separatorSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)

        var words: [String] = []
        var previousMatchEnd: String.Index?
        for match in regex.matches(in: text, range: range) {
            guard let matchRange = Range(match.range, in: text) else { continue }
            defer { previousMatchEnd = matchRange.upperBound }
            if let previousMatchEnd, text[previousMatchEnd ..< matchRange.lowerBound].trimmingCharacters(in: separatorSet).isEmpty {
                continue
            }
            let before = text[..<matchRange.lowerBound]
            if let word = before.components(separatedBy: wordBoundary).last(where: { !$0.isEmpty }) {
                words.append(word.lowercased())
            }
        }
        return words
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
