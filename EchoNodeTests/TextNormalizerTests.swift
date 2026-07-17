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

    /// Fail-safe: punctuation-only input strips to nothing, which is more
    /// likely a regex edge case than an intended empty result.
    @Test func punctuationOnlyTextIsLeftUntouched() {
        #expect(TextNormalizer.normalize("...") == "...")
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
