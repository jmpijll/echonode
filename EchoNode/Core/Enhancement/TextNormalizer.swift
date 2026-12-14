import Foundation

/// Final cleanup pass: fixes whitespace/punctuation artifacts left behind by
/// the earlier rule stages (filler removal, self-correction, dictionary
/// replacement) and ensures the result reads like a proper sentence.
nonisolated enum TextNormalizer {
    // All patterns are fixed literals, so they are always valid.
    // swiftlint:disable force_try
    private static let collapseWhitespaceRegex = try! NSRegularExpression(pattern: "\\s{2,}")
    private static let spaceBeforePunctuationRegex = try! NSRegularExpression(pattern: "\\s+([,.!?])")
    // swiftlint:enable force_try

    /// The ASR engine occasionally emits a stray leading fragment (observed
    /// live: Parakeet transcribing a leading noise segment as ". "), which
    /// nothing else in the pipeline strips. Deliberately narrow: a blanket
    /// `\p{P}` also ate meaningful openers that must survive, such as Spanish
    /// "¿"/"¡", quotes, parentheses and symbol-prefixed snippet expansions
    /// ("@jamie", "#tag", "/Users/jamie"). Only separator/closing punctuation
    /// that is *detached* from the text counts as stray; a period attached to
    /// a token (".NET", ".env", "./script", "../foo") is meaningful.
    private static let strayLeadingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "-", "—", "–"]
    /// Openers skipped when capitalizing the first letter inside a paired
    /// delimiter ("¿cómo estás?" → "¿Cómo estás?").
    private static let openingDelimiters: Set<Character> = ["¿", "¡", "\"", "“", "'", "‘", "("]
    /// Closers looked past when deciding whether the text already ends in
    /// terminal punctuation ("“hello!”" must not become "“Hello!”.").
    private static let closingDelimiters: Set<Character> = ["\"", "”", "'", "’", ")"]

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
        // Strip before collapsing spaces before punctuation: otherwise
        // ". .NET" fuses into "..NET" and ". ./script" into "../script",
        // and the detached stray run is no longer recognizable.
        result = strippingLeadingPunctuation(result)
        result = replacing(spaceBeforePunctuationRegex, in: result, template: "$1")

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

    /// Repeatedly drops a leading run of stray punctuation that is followed by
    /// whitespace (". hello", ", hi", "— hi"), so a second stray fragment
    /// behind the first is removed too. A run attached to the next character
    /// is left alone: ".NET", ".env", "./script" and "../foo" are tokens.
    ///
    /// Fail-safe like the rest of the pipeline's stages: a transcript that is
    /// *entirely* punctuation would strip to nothing, which is more likely a
    /// regex edge case than an intentional empty result — leave the original
    /// text untouched rather than losing it.
    private static func strippingLeadingPunctuation(_ text: String) -> String {
        var result = text
        while let stripped = strippingOneStrayRun(result) {
            result = stripped
        }
        return result.isEmpty ? text : result
    }

    private static func strippingOneStrayRun(_ text: String) -> String? {
        var end = text.startIndex
        while end < text.endIndex, strayLeadingPunctuation.contains(text[end]) {
            end = text.index(after: end)
        }
        guard end > text.startIndex, end < text.endIndex, text[end].isWhitespace else { return nil }
        let stripped = String(text[end...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    private static func looksLikeBareToken(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        // Snippet expansions can be a handle, hashtag, path or dot-prefixed
        // token rather than an address; "jamie" becomes "@jamie" and ".net"
        // becomes ".NET", neither of which may gain a terminal period.
        if let first = text.first, "@#/.".contains(first) {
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

    /// Skips a leading opening delimiter so the letter inside it is
    /// capitalized: "¿cómo estás?" → "¿Cómo estás?", "“hello”" → "“Hello”".
    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let index = text.firstIndex(where: { !openingDelimiters.contains($0) }) else { return text }
        let first = text[index]
        return text[..<index] + first.uppercased() + text[text.index(after: index)...]
    }

    /// Looks past trailing closing delimiters before checking for terminal
    /// punctuation, so a quote around an exclamation does not earn a period:
    /// "“hello!”" → "“Hello!”".
    private static func ensuringTerminalPunctuation(_ text: String) -> String {
        guard let contentEnd = text.lastIndex(where: { !closingDelimiters.contains($0) }) else { return text }
        return ".!?".contains(text[contentEnd]) ? text : text + "."
    }
}
