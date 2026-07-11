import Foundation

/// Reformats a spoken enumeration ("first, buy milk, second, get eggs…")
/// into a numbered list.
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
    private static let ordinalRegex: NSRegularExpression = {
        let words = ["first", "second", "third", "fourth", "fifth", "sixth", "next", "finally", "lastly"]
        let pattern = "^(?:\(words.joined(separator: "|")))\\b,?\\s*"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    static func format(_ text: String) -> String {
        let clauses = text
            .split(whereSeparator: { $0 == "," || $0 == "." })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard clauses.count >= 2 else { return text }

        var leadIn: [String] = []
        var items: [String] = []
        var currentItem: String?

        for clause in clauses {
            if let remainder = matchOrdinal(in: clause) {
                if let currentItem {
                    items.append(currentItem)
                }
                currentItem = remainder
            } else if let existing = currentItem {
                currentItem = existing.isEmpty ? clause : existing + " " + clause
            } else {
                leadIn.append(clause)
            }
        }
        if let currentItem {
            items.append(currentItem)
        }

        guard items.count >= 2, items.contains(where: { !$0.isEmpty }) else { return text }

        var lines = leadIn.isEmpty ? [] : [leadIn.joined(separator: ", ") + ":"]
        lines += items.enumerated().map { index, item in
            "\(index + 1). \(item.isEmpty ? item : capitalizingFirstLetter(item))"
        }
        return lines.joined(separator: "\n")
    }

    private static func matchOrdinal(in clause: String) -> String? {
        let range = NSRange(clause.startIndex..., in: clause)
        guard let match = ordinalRegex.firstMatch(in: clause, range: range),
              let matchRange = Range(match.range, in: clause)
        else {
            return nil
        }
        return String(clause[matchRange.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
