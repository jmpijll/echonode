@testable import EchoNode
import Testing

struct FillerWordRemoverTests {
    @Test func removesStandaloneFillers() {
        #expect(FillerWordRemover.remove(from: "um so I think we should uh go", language: .english) == "so I think we should go")
    }

    @Test func removesFillerWithTrailingComma() {
        #expect(FillerWordRemover.remove(from: "um, let's start", language: .english) == "let's start")
    }

    @Test func isCaseInsensitive() {
        #expect(FillerWordRemover.remove(from: "Um this is important", language: .english) == "this is important")
    }

    @Test func doesNotRemoveFillerSubstringsInsideOtherWords() {
        // "Uhmali" contains "uh" but is not the filler word.
        #expect(FillerWordRemover.remove(from: "This is Uhmali's book", language: .english) == "This is Uhmali's book")
    }

    @Test func textWithNoFillersIsUnchanged() {
        #expect(FillerWordRemover.remove(from: "Hello world", language: .english) == "Hello world")
    }

    // MARK: - Dutch (M12)

    @Test func removesDutchFillers() {
        #expect(FillerWordRemover.remove(from: "eh ik denk dat we ehm moeten gaan", language: .dutch) == "ik denk dat we moeten gaan")
    }

    @Test func dutchFillersAreNotRemovedUnderEnglish() {
        let text = "eh ik denk dat we ehm moeten gaan"
        #expect(FillerWordRemover.remove(from: text, language: .english) == text)
    }

    @Test func englishFillersAreNotRemovedUnderDutch() {
        let text = "um ik denk van wel"
        #expect(FillerWordRemover.remove(from: text, language: .dutch) == text)
    }

    // MARK: - German (M21)

    @Test func removesGermanFillers() {
        let result = FillerWordRemover.remove(from: "äh ich denke dass wir ähm gehen sollten", language: .german)
        #expect(result == "ich denke dass wir gehen sollten")
    }

    @Test func germanFillersAreNotRemovedUnderEnglish() {
        let text = "äh ich denke dass wir ähm gehen sollten"
        #expect(FillerWordRemover.remove(from: text, language: .english) == text)
    }

    @Test func doesNotRemoveGermanPrepositionUm() {
        // "um" is a common German preposition ("um die Ecke") — the canonical
        // false-positive M21's roadmap entry flagged; must not be stripped
        // even when German is the resolved language.
        let text = "um die Ecke ist ein Geschäft"
        #expect(FillerWordRemover.remove(from: text, language: .german) == text)
    }

    // MARK: - French (M21)

    @Test func removesFrenchFillers() {
        let result = FillerWordRemover.remove(from: "euh je pense que nous hum devrions y aller", language: .french)
        #expect(result == "je pense que nous devrions y aller")
    }

    @Test func frenchFillersAreNotRemovedUnderEnglish() {
        let text = "euh je pense que nous hum devrions y aller"
        #expect(FillerWordRemover.remove(from: text, language: .english) == text)
    }

    // MARK: - Spanish (M21)

    @Test func removesSpanishFillers() {
        #expect(FillerWordRemover.remove(from: "eh creo que em deberíamos ir", language: .spanish) == "creo que deberíamos ir")
    }

    @Test func doesNotRemoveSpanishDemonstrativeEste() {
        // "este" ("this") is a common demonstrative, colloquially also used
        // as a filler — the same ambiguity class as German "um"; must not be
        // stripped.
        let text = "este libro es muy interesante"
        #expect(FillerWordRemover.remove(from: text, language: .spanish) == text)
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageMatchesBothEnglishAndDutchFillers() {
        #expect(FillerWordRemover.remove(from: "um so eh let's go", language: .unknown) == "so let's go")
    }

    @Test func unknownLanguageDoesNotMatchGermanFrenchOrSpanishFillers() {
        // .unknown deliberately stays English+Dutch only (M21) — widening the
        // guess pool for a "no signal at all" state raises false-positive
        // risk. "ähm"/"hum"/"em" are chosen because they don't overlap with
        // any word already in the English or Dutch lists (unlike "eh"/"euh",
        // which are Dutch fillers too).
        let text = "ähm hum em let's go"
        #expect(FillerWordRemover.remove(from: text, language: .unknown) == text)
    }

    @Test func otherLanguageSkipsFillerRemovalEntirely() {
        // "um" is a common German preposition ("um die Ecke") — must not be stripped.
        let text = "um die Ecke ist ein Geschäft"
        #expect(FillerWordRemover.remove(from: text, language: .other) == text)
    }

    // MARK: - count (M55, Dictation Coach)

    @Test func countMatchesHowManyFillersRemoveWouldStrip() {
        #expect(FillerWordRemover.count(in: "um so I think we should uh go", language: .english) == 2)
    }

    @Test func countIsZeroForTextWithNoFillers() {
        #expect(FillerWordRemover.count(in: "Hello world", language: .english) == 0)
    }

    @Test func countRespectsTheSameLanguageScopingAsRemove() {
        // Same false-positive guard as `remove` — German "um" (preposition) never counts.
        #expect(FillerWordRemover.count(in: "um die Ecke ist ein Geschäft", language: .german) == 0)
    }

    @Test func countDoesNotDoubleCountSubstringsInsideOtherWords() {
        #expect(FillerWordRemover.count(in: "This is Uhmali's book", language: .english) == 0)
    }
}
