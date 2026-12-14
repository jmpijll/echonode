import Foundation

/// One "say this, get that instead" mapping — the shared shape behind both
/// the personal dictionary (spelling/terminology corrections) and voice
/// snippets (cue phrase → full expansion text).
nonisolated struct PhraseReplacement {
    let phrase: String
    let replacement: String
}

/// Case-insensitive, whole-phrase find-and-replace over a transcript.
///
/// All replacements are found in a single pass over the original text (one
/// alternation regex, longest phrase first so a longer trigger wins over a
/// shorter one it contains) rather than applied one at a time — sequential
/// application would let one replacement's *output* text get matched and
/// mangled by a later phrase's trigger.
nonisolated enum PhraseReplacer {
    static func apply(_ replacements: [PhraseReplacement], to text: String) -> String {
        let candidates = replacements
            .filter { !$0.phrase.isEmpty }
            .sorted { $0.phrase.count > $1.phrase.count }
        guard !candidates.isEmpty else { return text }

        let pattern = candidates
            .map { candidate in
                "(\(leadingBoundary(for: candidate.phrase))"
                    + "\(NSRegularExpression.escapedPattern(for: candidate.phrase))"
                    + "\(trailingBoundary(for: candidate.phrase)))"
            }
            .joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var result = ""
        var cursor = 0

        for match in regex.matches(in: text, range: fullRange) {
            // Group indices are 1-based and line up with `candidates`, in order.
            guard let groupIndex = (1 ... candidates.count).first(where: { match.range(at: $0).location != NSNotFound }) else {
                continue
            }
            let matchRange = match.range(at: groupIndex)
            guard matchRange.location >= cursor else { continue } // overlapping match already consumed

            result += nsText.substring(with: NSRange(location: cursor, length: matchRange.location - cursor))
            result += candidates[groupIndex - 1].replacement
            cursor = matchRange.location + matchRange.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    /// `\b` only forms a boundary next to a word character, so a bare
    /// `\b...\b` can never match a phrase that starts or ends with `+`, `#`,
    /// `.` or `@` ("c++", "c#", ".net", "@work") — the entries existed only on
    /// paper. Each edge gets the guard its own character class needs: a word
    /// edge keeps `\b`; a non-word edge only has to avoid being swallowed by a
    /// longer word, which still keeps "york" out of "newyork".
    private static func leadingBoundary(for phrase: String) -> String {
        isWordEdge(phrase.first) ? "\\b" : "(?<!\\w)"
    }

    private static func trailingBoundary(for phrase: String) -> String {
        isWordEdge(phrase.last) ? "\\b" : "(?!\\w)"
    }

    private static func isWordEdge(_ character: Character?) -> Bool {
        guard let character else { return true }
        return character.isLetter || character.isNumber || character == "_"
    }
}
