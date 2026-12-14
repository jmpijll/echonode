import Foundation

/// Final cleanup pass: fixes whitespace/punctuation artifacts left behind by
/// the earlier rule stages (filler removal, self-correction, dictionary
/// replacement) and ensures the result reads like a proper sentence.
nonisolated enum TextNormalizer {
    // All patterns are fixed literals, so they are always valid.
    // swiftlint:disable force_try
    private static let collapseWhitespaceRegex = try! NSRegularExpression(pattern: "\\s{2,}")
    private static let spaceBeforePunctuationRegex = try! NSRegularExpression(pattern: "\\s+([,.!?])")
    /// Matches a leading run of stray separator/closing punctuation and
    /// whitespace — the ASR engine occasionally emits a stray leading fragment
    /// (observed live: Parakeet transcribing a leading noise segment as ". "),
    /// which nothing else in the pipeline strips. Deliberately narrow: a
    /// blanket `\p{P}` also ate meaningful openers that must survive, such as
    /// Spanish "¿"/"¡", quotes, parentheses and symbol-prefixed snippet
    /// expansions ("@jamie", "#tag", "/Users/jamie"). Runs before
    /// `ListFormatter` (which hasn't added any numbering yet at this point in
    /// `EnhancementPipeline`), so there's no risk of eating a list marker.
    private static let leadingPunctuationRegex = try! NSRegularExpression(pattern: "^[.,;:!?\\-—–\\s]+")
    // swiftlint:enable force_try

    /// `applySentenceCasing` gates capitalizing the first letter and adding
    /// terminal punctuation — the two rules that turn dictated prose
    /// into a proper sentence also actively corrupt dictated code/identifiers
    /// ("user name" meant to become `userName` should not arrive as
    /// "User name."). Whitespace/stray-punctuation cleanup still always
    /// applies regardless, since that's never desirable in either context.
    static func normalize(_ text: String, applySentenceCasing: Bool = true) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return result }

        result = replacing(collapseWhitespaceRegex, in: result, template: " ")
        result = replacing(spaceBeforePunctuationRegex, in: result, template: "$1")
        result = strippingLeadingPunctuation(result)

        guard applySentenceCasing else { return result }

        // A dictation that was *entirely* a snippet cue (e.g. just "my
        // email") expands to a bare address/URL or symbol-prefixed token by
        // this point — sentence casing and a trailing period would corrupt it.
        // Only skips when the whole result is one such token; an address
        // embedded in a longer sentence is untouched.
        guard !looksLikeBareToken(result) else { return result }

        result = capitalizingFirstLetter(result)
        result = ensuringTerminalPunctuation(result)
        return result
    }

    /// Fail-safe like the rest of the pipeline's stages: a transcript that
    /// is *entirely* punctuation would strip to nothing, which is more
    /// likely a regex edge case than an intentional empty result — leave
    /// the original text untouched rather than losing it.
    private static func strippingLeadingPunctuation(_ text: String) -> String {
        let stripped = replacing(leadingPunctuationRegex, in: text, template: "")
        return stripped.isEmpty ? text : stripped
    }

    private static func looksLikeBareToken(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        // Snippet expansions can be a handle, hashtag or path rather than an
        // address; "jamie" becomes "@jamie" and must not become "@jamie.".
        if let first = text.first, "@#/".contains(first) {
            return true
        }
        if text.contains("@"), text.contains(".") {
            return true
        }
        let lowercased = text.lowercased()
        return lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://") || lowercased.hasPrefix("www.")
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
