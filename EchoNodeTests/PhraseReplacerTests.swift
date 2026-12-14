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

    // MARK: - Phrases with non-word edges

    /// `\b` never forms a boundary next to `+`, `#`, `.` or `@`, so these
    /// entries could not match at all before the per-edge guards.
    @Test func matchesPhrasesThatEndWithNonWordCharacters() {
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "use c++ today") == "use C++ today")
        #expect(PhraseReplacer.apply([.init(phrase: "c#", replacement: "C#")], to: "learn c# today") == "learn C# today")
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "c++, yes") == "C++, yes")
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "we use c++.") == "we use C++.")
    }

    @Test func matchesPhrasesThatStartWithNonWordCharacters() {
        #expect(PhraseReplacer.apply([.init(phrase: ".net", replacement: ".NET")], to: "see .net core") == "see .NET core")
        #expect(PhraseReplacer.apply([.init(phrase: "@work", replacement: "Work")], to: "email @work.") == "email Work.")
    }

    @Test func nonWordEdgesStillDoNotMatchInsideALongerWord() {
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "use c++foo") == "use c++foo")
        #expect(PhraseReplacer.apply([.init(phrase: ".net", replacement: ".NET")], to: "open foo.net") == "open foo.net")
        #expect(PhraseReplacer.apply([.init(phrase: "@work", replacement: "Work")], to: "write me@work") == "write me@work")
        #expect(PhraseReplacer.apply([.init(phrase: "york", replacement: "York")], to: "newyork") == "newyork")
    }

    @Test func wordEdgesStillRequireAWholeWordBoundary() {
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "the c+++ variant") == "the C+++ variant")
        #expect(PhraseReplacer.apply([.init(phrase: "york", replacement: "York")], to: "york, new york") == "York, new York")
    }

    /// Swift treats "²" as a number and ICU treats it as a non-word
    /// character; classification must follow ICU or the guards disagree
    /// with the regex engine that actually runs them.
    @Test func classifiesEdgesWithICUWordRules() {
        #expect(PhraseReplacer.apply([.init(phrase: "²", replacement: "squared")], to: "use ² today") == "use squared today")
        #expect(PhraseReplacer.apply([.init(phrase: "²", replacement: "squared")], to: "x²y") == "x²y")
    }

    @Test func nonWordPhrasesMatchBesidePunctuation() {
        #expect(PhraseReplacer.apply([.init(phrase: "@work", replacement: "Work")], to: "(@work)") == "(Work)")
        #expect(PhraseReplacer.apply([.init(phrase: "c++", replacement: "C++")], to: "I like c++.") == "I like C++.")
    }

    @Test func accentedWordEdgesStillUseWholeWordBoundaries() {
        #expect(PhraseReplacer.apply([.init(phrase: "café", replacement: "Café")], to: "the CAFÉ here") == "the Café here")
        #expect(PhraseReplacer.apply([.init(phrase: "café", replacement: "Café")], to: "cafés") == "cafés")
    }
}
