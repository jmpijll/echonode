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
}
