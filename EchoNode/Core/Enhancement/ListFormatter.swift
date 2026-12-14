import Foundation

/// Reformats a spoken enumeration ("first, buy milk, second, get eggs…")
/// into a numbered list. Language-aware.
///
/// Conservative by design: only clauses that lead with a recognized ordinal
/// word start a new list item — the safety net is the leading-anchor regex,
/// which rejects mid-clause mentions ("this is my second time" doesn't
/// match since the clause doesn't *start* with "second"). Content is paired
/// to the ordinal that precedes it, so it copes with ASR punctuating a
/// pause after the ordinal word itself ("First, buy milk…") as well as
/// without one ("first buy milk…"). Known limitation: two unrelated
/// sentences that each happen to start with a different ordinal word back
/// to back would still be misread as a list — acceptable for a v1 heuristic.
nonisolated enum ListFormatter {
    private static let englishOrdinalWords = ["first", "second", "third", "fourth", "fifth", "sixth", "next", "finally", "lastly"]
    private static let dutchOrdinalWords = [
        "eerst", "tweede", "derde", "vierde", "vijfde", "zesde", "vervolgens", "tenslotte", "als laatste"
    ]
    private static let germanOrdinalWords = [
        "erstens", "zweitens", "drittens", "viertens", "fünftens", "sechstens", "dann", "schließlich", "zuletzt"
    ]
    private static let frenchOrdinalWords = [
        "premièrement", "deuxièmement", "troisièmement", "quatrièmement", "cinquièmement", "sixièmement",
        "ensuite", "enfin", "pour finir"
    ]
    private static let spanishOrdinalWords = [
        "primero", "segundo", "tercero", "cuarto", "quinto", "sexto", "luego", "finalmente", "por último"
    ]

    private static let englishOrdinalRegex = makeOrdinalRegex(englishOrdinalWords)
    private static let dutchOrdinalRegex = makeOrdinalRegex(dutchOrdinalWords)
    private static let germanOrdinalRegex = makeOrdinalRegex(germanOrdinalWords)
    private static let frenchOrdinalRegex = makeOrdinalRegex(frenchOrdinalWords)
    private static let spanishOrdinalRegex = makeOrdinalRegex(spanishOrdinalWords)
    private static let combinedOrdinalRegex = makeOrdinalRegex(englishOrdinalWords + dutchOrdinalWords)

    /// Dutch speakers commonly introduce a list item as "Op 1 staat …" /
    /// "Op twee is …" ("At 1 is …") rather than with an ordinal word —
    /// live-observed in real dictation history. The verb ("staat"/"is") is
    /// required, not optional: without it, "Op 5 mei is het feest" (a
    /// perfectly ordinary date expression) would also match. Requiring the
    /// verb immediately after the number rules that out, since a date
    /// expression always has the month name in between. "een" (one) is
    /// deliberately excluded from the number alternation since it's also
    /// the indefinite article ("a"/"an"); digit "1" covers that case.
    private static let dutchPositionalRegex: NSRegularExpression = {
        let numbers = "\\d+|twee|drie|vier|vijf|zes|zeven|acht|negen|tien"
        let pattern = "^Op\\s+(?:\(numbers))\\b,?\\s*(?:staat|is)\\b,?\\s*"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    private struct Clause {
        let text: String
        /// The `,` or `.` that ended this clause in the original text, if any.
        let separator: Character?
    }

    static func format(_ text: String, language: EnhancementLanguage) -> String {
        let clauses = clauses(in: text)
        guard clauses.count >= 2 else { return text }

        var leadIn: [String] = []
        var items: [String] = []
        var currentItem: String?
        var previousSeparator: Character?

        for clause in clauses {
            if let remainder = matchOrdinal(in: clause.text, language: language) {
                if let currentItem {
                    items.append(currentItem)
                }
                currentItem = remainder
            } else if let existing = currentItem {
                // A continuation clause keeps the punctuation that introduced
                // it; dropping it would merge unrelated clauses into a run-on.
                currentItem = existing.isEmpty
                    ? clause.text
                    : existing + successor(of: previousSeparator) + clause.text
            } else {
                leadIn.append(clause.text)
            }
            previousSeparator = clause.separator
        }
        if let currentItem {
            items.append(currentItem)
        }
        // An ordinal with no content ("First, buy milk. Second.") must never
        // emit a blank "2. " row; dropping it leaves a real list or, when only
        // one item remains, falls back to the original text below.
        items = items.filter { !$0.isEmpty }

        guard items.count >= 2 else { return text }

        var lines = leadIn.isEmpty ? [] : [leadIn.joined(separator: ", ") + ":"]
        lines += items.enumerated().map { index, item in
            "\(index + 1). \(capitalizingFirstLetter(item))"
        }
        return lines.joined(separator: "\n")
    }

    /// Common title and Latin abbreviations whose period is not a sentence
    /// boundary ("Dr. Second", "e.g. this"). Compared already lowercased.
    /// "etc" is deliberately absent: it commonly ends a sentence ("…, etc."),
    /// so its period must be able to introduce a new ordinal.
    private static let abbreviations = ["dr", "mr", "mrs", "ms", "prof", "st", "sr", "jr", "vs", "e.g", "i.e"]

    /// Splits at `,` or `.` only when whitespace or the end of the text
    /// follows, so a decimal ("3.50"), a domain ("mail.google.com") or a title
    /// abbreviation ("Dr. Second") stays inside its clause instead of being
    /// torn apart. The separator is kept with the clause so re-joined
    /// continuations can restore it.
    private static func clauses(in text: String) -> [Clause] {
        var result: [Clause] = []
        var current = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let detached = next == text.endIndex || text[next].isWhitespace
            let abbreviation = character == "." && isAbbreviation(endingAt: index, in: text)
            if character == "," || character == ".", detached, !abbreviation {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(Clause(text: trimmed, separator: character))
                }
                current = ""
            } else {
                current.append(character)
            }
            index = next
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result.append(Clause(text: trimmed, separator: nil))
        }
        return result
    }

    /// The token immediately before the period, when it is a known
    /// abbreviation. Scans letters and interior periods so "e.g." and "i.e."
    /// are matched whole.
    private static func isAbbreviation(endingAt period: String.Index, in text: String) -> Bool {
        var start = period
        while start > text.startIndex {
            let previous = text.index(before: start)
            let character = text[previous]
            guard character.isLetter || character == "." else { break }
            start = previous
        }
        guard start < period else { return false }
        return abbreviations.contains(text[start ..< period].lowercased())
    }

    /// The text that replaces a clause's original separator when a
    /// continuation clause is folded back into its item.
    private static func successor(of separator: Character?) -> String {
        guard let separator else { return " " }
        return separator == "." ? ". " : ", "
    }

    private static func matchOrdinal(in clause: String, language: EnhancementLanguage) -> String? {
        if let regex = ordinalRegex(for: language), let remainder = firstMatchRemainder(regex, in: clause) {
            return remainder
        }
        guard language == .dutch || language == .unknown else { return nil }
        return firstMatchRemainder(dutchPositionalRegex, in: clause)
    }

    private static func firstMatchRemainder(_ regex: NSRegularExpression, in clause: String) -> String? {
        let range = NSRange(clause.startIndex..., in: clause)
        guard let match = regex.firstMatch(in: clause, range: range),
              let matchRange = Range(match.range, in: clause)
        else {
            return nil
        }
        return String(clause[matchRange.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    private static func ordinalRegex(for language: EnhancementLanguage) -> NSRegularExpression? {
        switch language {
        case .english: englishOrdinalRegex
        case .dutch: dutchOrdinalRegex
        case .german: germanOrdinalRegex
        case .french: frenchOrdinalRegex
        case .spanish: spanishOrdinalRegex
        case .unknown: combinedOrdinalRegex
        case .other: nil
        }
    }

    private static func makeOrdinalRegex(_ words: [String]) -> NSRegularExpression {
        let pattern = "^(?:\(words.joined(separator: "|")))\\b,?\\s*"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
