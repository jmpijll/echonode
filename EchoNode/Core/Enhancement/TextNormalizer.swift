import Foundation

/// Final cleanup pass: fixes whitespace/punctuation artifacts left behind by
/// the earlier rule stages (filler removal, self-correction, dictionary
/// replacement) and ensures the result reads like a proper sentence.
nonisolated enum TextNormalizer {
    // Both patterns are fixed literals, so they are always valid.
    // swiftlint:disable force_try
    private static let collapseWhitespaceRegex = try! NSRegularExpression(pattern: "\\s{2,}")
    private static let spaceBeforePunctuationRegex = try! NSRegularExpression(pattern: "\\s+([,.!?])")
    // swiftlint:enable force_try

    static func normalize(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return result }

        result = replacing(collapseWhitespaceRegex, in: result, template: " ")
        result = replacing(spaceBeforePunctuationRegex, in: result, template: "$1")
        result = capitalizingFirstLetter(result)
        result = ensuringTerminalPunctuation(result)
        return result
    }

    private static func replacing(_ regex: NSRegularExpression, in text: String, template: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func ensuringTerminalPunctuation(_ text: String) -> String {
        guard let last = text.last, !".!?".contains(last) else { return text }
        return text + "."
    }
}
