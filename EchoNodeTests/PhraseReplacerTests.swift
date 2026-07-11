@testable import EchoNode
import Testing

struct PhraseReplacerTests {
    @Test func replacesAWholePhraseCaseInsensitively() {
        let result = PhraseReplacer.apply([PhraseReplacement(phrase: "git hub", replacement: "GitHub")], to: "check my git hub profile")
        #expect(result == "check my GitHub profile")
    }

    @Test func doesNotReplacePartialWordMatches() {
        let result = PhraseReplacer.apply([PhraseReplacement(phrase: "art", replacement: "ART")], to: "she started the car")
        #expect(result == "she started the car")
    }

    @Test func longerPhrasesTakePrecedenceOverShorterOnes() {
        let replacements = [
            PhraseReplacement(phrase: "new york", replacement: "New York City"),
            PhraseReplacement(phrase: "york", replacement: "SHOULD NOT APPEAR")
        ]
        let result = PhraseReplacer.apply(replacements, to: "flying to new york tomorrow")
        #expect(result == "flying to New York City tomorrow")
    }

    @Test func emptyReplacementListLeavesTextUnchanged() {
        #expect(PhraseReplacer.apply([], to: "hello world") == "hello world")
    }
}
