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
}
