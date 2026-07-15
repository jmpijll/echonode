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

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageMatchesBothEnglishAndDutchFillers() {
        #expect(FillerWordRemover.remove(from: "um so eh let's go", language: .unknown) == "so let's go")
    }

    @Test func otherLanguageSkipsFillerRemovalEntirely() {
        // "um" is a common German preposition ("um die Ecke") — must not be stripped.
        let text = "um die Ecke ist ein Geschäft"
        #expect(FillerWordRemover.remove(from: text, language: .other) == text)
    }
}
