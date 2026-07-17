import Foundation

/// Result of scanning a transcript for the "press enter" spoken command.
nonisolated struct EnterCommandExtraction: Equatable {
    let text: String
    let shouldPressEnter: Bool
}

/// Detects and strips the "press enter" / "press return" spoken command so
/// `DictationCoordinator` can synthesize a Return keystroke after insertion
/// instead of typing the phrase itself. Language-aware (M12).
///
/// Only ever produces a single `shouldPressEnter` for the whole dictation —
/// same as the pre-M12 English-only behavior — so several mentions (e.g.
/// three "Enter"s marking three separate lines) all collapse into one
/// Return press at the very end, after every other line has already been
/// inserted as one continuous block. True interspersed multi-line insertion
/// would be a materially bigger feature and is out of scope here.
nonisolated enum EnterCommandDetector {
    private static let englishPhrases = ["press enter", "press return"]
    private static let dutchPhrases = ["druk op enter", "druk op return"]
    private static let germanPhrases = ["drücke enter", "drücke die eingabetaste"]
    private static let frenchPhrases = ["appuie sur entrée", "appuie sur enter"]
    private static let spanishPhrases = ["presiona intro", "presiona enter"]

    private static let englishRegex = makeRegex(englishPhrases)
    private static let dutchRegex = makeRegex(dutchPhrases)
    private static let germanRegex = makeRegex(germanPhrases)
    private static let frenchRegex = makeRegex(frenchPhrases)
    private static let spanishRegex = makeRegex(spanishPhrases)
    private static let combinedRegex = makeRegex(englishPhrases + dutchPhrases)

    static func extract(from text: String, language: EnhancementLanguage) -> EnterCommandExtraction {
        let (afterPhrase, matchedPhrase) = strippingPhrase(from: text, language: language)
        let (afterBareEnter, matchedBareEnter) = strippingBareEnterClauses(from: afterPhrase, language: language)

        guard matchedPhrase || matchedBareEnter else {
            return EnterCommandExtraction(text: text, shouldPressEnter: false)
        }
        return EnterCommandExtraction(text: afterBareEnter.trimmingCharacters(in: .whitespaces), shouldPressEnter: true)
    }

    private static func strippingPhrase(from text: String, language: EnhancementLanguage) -> (text: String, matched: Bool) {
        guard let regex = phraseRegex(for: language) else { return (text, false) }
        let range = NSRange(text.startIndex..., in: text)
        guard regex.firstMatch(in: text, range: range) != nil else { return (text, false) }
        let stripped = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        return (stripped, true)
    }

    /// Bare "enter"/"return" only counts as the command when it's an entire
    /// clause by itself (e.g. "...done eating. Enter. ...") — never matched
    /// as a substring anywhere, since unlike "press enter" it's also an
    /// ordinary word in some contexts. Dutch-only: "enter" isn't a native
    /// Dutch verb the way "enter"/"return" are common English verbs, so
    /// there's far less ambiguity to guard against — live-observed in real
    /// Dutch dictation history using a bare "Enter" between sentences as
    /// the actual spoken command. Deliberately not extended to German/
    /// French/Spanish (M21): this pattern was justified by a real,
    /// live-observed usage case for Dutch specifically, not by general
    /// principle — there's no equivalent evidence yet for the other three.
    private static func strippingBareEnterClauses(from text: String, language: EnhancementLanguage) -> (text: String, matched: Bool) {
        guard language == .dutch || language == .unknown else { return (text, false) }
        let clauses = text.components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var matched = false
        let kept = clauses.filter { clause in
            guard clause.caseInsensitiveCompare("enter") == .orderedSame else { return true }
            matched = true
            return false
        }
        guard matched else { return (text, false) }
        // Trailing terminal punctuation is TextNormalizer's job, later in
        // the pipeline — rejoin just the surviving clause content.
        return (kept.filter { !$0.isEmpty }.joined(separator: ". "), true)
    }

    private static func phraseRegex(for language: EnhancementLanguage) -> NSRegularExpression? {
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
        let pattern = "\\b(?:\(escaped))\\b[,.!]?\\s*"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }
}
