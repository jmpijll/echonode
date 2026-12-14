@testable import EchoNode
import Testing

struct TextNormalizerTests {
    @Test func trimsAndCollapsesWhitespace() {
        #expect(TextNormalizer.normalize("  hello   world  ") == "Hello world.")
    }

    @Test func removesSpaceBeforePunctuation() {
        #expect(TextNormalizer.normalize("hello , world .") == "Hello, world.")
    }

    @Test func capitalizesFirstLetter() {
        #expect(TextNormalizer.normalize("hello") == "Hello.")
    }

    @Test func doesNotDuplicateExistingTerminalPunctuation() {
        #expect(TextNormalizer.normalize("hello!") == "Hello!")
        #expect(TextNormalizer.normalize("hello?") == "Hello?")
    }

    @Test func emptyTextStaysEmpty() {
        #expect(TextNormalizer.normalize("   ") == "")
    }

    // MARK: - Leading stray punctuation

    /// Live-observed: Parakeet occasionally transcribes a leading noise
    /// segment as a stray ". " before the real sentence starts.
    @Test func stripsLeadingPeriodAndSpace() {
        #expect(TextNormalizer.normalize(". hello world") == "Hello world.")
    }

    @Test func stripsLeadingCommaAndWhitespace() {
        #expect(TextNormalizer.normalize(",  hello") == "Hello.")
    }

    @Test func doesNotStripPunctuationThatIsNotLeading() {
        #expect(TextNormalizer.normalize("hello, world") == "Hello, world.")
    }

    @Test func stripsLeadingColonSemicolonAndDashes() {
        #expect(TextNormalizer.normalize("; hello") == "Hello.")
        #expect(TextNormalizer.normalize(": hello") == "Hello.")
        #expect(TextNormalizer.normalize("— hello") == "Hello.")
        #expect(TextNormalizer.normalize("– hello") == "Hello.")
        #expect(TextNormalizer.normalize("- hello") == "Hello.")
    }

    @Test func stripsSeveralDetachedStrayRuns() {
        #expect(TextNormalizer.normalize(".. . hello") == "Hello.")
        #expect(TextNormalizer.normalize("— — hello") == "Hello.")
    }

    /// A period attached to the next token is a meaningful prefix, not a
    /// stray fragment: ".NET", ".env", "./script" and "../foo".
    @Test func keepsDotPrefixedTokensAttachedToTheirText() {
        #expect(TextNormalizer.normalize(".NET") == ".NET")
        #expect(TextNormalizer.normalize(".env") == ".env")
        #expect(TextNormalizer.normalize("./script") == "./script")
        #expect(TextNormalizer.normalize("../foo") == "../foo")
    }

    /// Fail-safe: punctuation-only input strips to nothing, which is more
    /// likely a regex edge case than an intended empty result.
    @Test func punctuationOnlyTextIsLeftUntouched() {
        #expect(TextNormalizer.normalize("...") == "...")
    }

    // MARK: - Meaningful leading punctuation is preserved

    /// The old blanket `\p{P}` ate these openers; each carries meaning and
    /// must survive the stray-punctuation pass. Capitalization also skips the
    /// opener so the letter inside it gets the capital.
    @Test func keepsAndCapitalizesInsideSpanishInvertedPunctuation() {
        #expect(TextNormalizer.normalize("¿Cómo estás?") == "¿Cómo estás?")
        #expect(TextNormalizer.normalize("¿cómo estás?") == "¿Cómo estás?")
        #expect(TextNormalizer.normalize("¡hola!") == "¡Hola!")
    }

    @Test func keepsLeadingQuotesAndParenthesesAndCapitalizesInsideThem() {
        #expect(TextNormalizer.normalize("\"hello\"") == "\"Hello\".")
        #expect(TextNormalizer.normalize("“hello”") == "“Hello”.")
        #expect(TextNormalizer.normalize("(note)") == "(Note).")
    }

    /// The closing quote hides the exclamation from the terminal-punctuation
    /// check; without looking past it, "“Hello!”" gained a spurious period.
    @Test func doesNotAddTerminalPunctuationPastAClosingDelimiter() {
        #expect(TextNormalizer.normalize("“hello!”") == "“Hello!”")
        #expect(TextNormalizer.normalize("\"hello!\"") == "\"Hello!\"")
        #expect(TextNormalizer.normalize("(done!)") == "(Done!)")
    }

    /// A dictation that was only a snippet cue can expand to a handle,
    /// hashtag or path — not just an address — and must stay untouched.
    @Test func keepsSymbolPrefixedSnippetExpansionsVerbatim() {
        #expect(TextNormalizer.normalize("@jamie") == "@jamie")
        #expect(TextNormalizer.normalize("#tag") == "#tag")
        #expect(TextNormalizer.normalize("/Users/jamie") == "/Users/jamie")
    }

    // MARK: - Bare email/URL guard (M12)

    /// A dictation that was entirely a snippet cue (e.g. just "my email")
    /// expands to a bare address by this point — must not get
    /// sentence-cased or have a period appended.
    @Test func bareEmailAddressIsNotCapitalizedOrPunctuated() {
        #expect(TextNormalizer.normalize("jamie@example.com") == "jamie@example.com")
    }

    @Test func bareURLIsNotCapitalizedOrPunctuated() {
        #expect(TextNormalizer.normalize("https://example.com") == "https://example.com")
        #expect(TextNormalizer.normalize("www.example.com") == "www.example.com")
    }

    @Test func anEmailEmbeddedInALongerSentenceIsStillNormalizedNormally() {
        #expect(TextNormalizer.normalize("reach me at jamie@example.com") == "Reach me at jamie@example.com.")
    }

    // MARK: - applySentenceCasing (M24)

    /// Auto-capitalizing and adding a trailing period corrupts dictated
    /// identifiers/code — `applySentenceCasing: false` skips both while
    /// still collapsing whitespace and stripping stray leading punctuation.
    @Test func sentenceCasingCanBeDisabled() {
        #expect(TextNormalizer.normalize("user name", applySentenceCasing: false) == "user name")
        #expect(TextNormalizer.normalize("getUserName", applySentenceCasing: false) == "getUserName")
    }

    @Test func disablingSentenceCasingStillCollapsesWhitespaceAndStripsLeadingPunctuation() {
        #expect(TextNormalizer.normalize("  user   name  ", applySentenceCasing: false) == "user name")
        #expect(TextNormalizer.normalize(". user name", applySentenceCasing: false) == "user name")
    }

    @Test func sentenceCasingDefaultsToOnForExistingCallers() {
        #expect(TextNormalizer.normalize("hello") == "Hello.")
    }
}
