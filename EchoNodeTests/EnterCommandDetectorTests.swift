@testable import EchoNode
import Testing

struct EnterCommandDetectorTests {
    @Test func detectsAndStripsPressEnter() {
        let result = EnterCommandDetector.extract(from: "Dear team press enter", language: .english)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Dear team")
    }

    @Test func detectsPressReturnToo() {
        let result = EnterCommandDetector.extract(from: "That's all press return", language: .english)
        #expect(result.shouldPressEnter)
        #expect(result.text == "That's all")
    }

    @Test func isCaseInsensitive() {
        let result = EnterCommandDetector.extract(from: "Done Press Enter", language: .english)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Done")
    }

    @Test func textWithoutTheCommandIsUnaffected() {
        let result = EnterCommandDetector.extract(from: "Hello world", language: .english)
        #expect(!result.shouldPressEnter)
        #expect(result.text == "Hello world")
    }

    @Test func bareEnterIsNotTreatedAsACommandInEnglish() {
        // "enter" is an ordinary English verb ("enter the room") — only the
        // full "press enter"/"press return" phrase counts for English.
        let result = EnterCommandDetector.extract(from: "Please enter the room quietly", language: .english)
        #expect(!result.shouldPressEnter)
        #expect(result.text == "Please enter the room quietly")
    }

    // MARK: - Dutch (M12)

    @Test func detectsAndStripsDutchPressEnterPhrase() {
        let result = EnterCommandDetector.extract(from: "Beste team druk op enter", language: .dutch)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Beste team")
    }

    /// Live-observed in real dictation history: the user said a bare
    /// "Enter" as its own clause between sentences, not a full phrase.
    /// No trailing terminal punctuation at this stage — that's
    /// `TextNormalizer`'s job, later in the pipeline.
    @Test func detectsBareDutchEnterAsAnIsolatedClause() {
        let result = EnterCommandDetector.extract(
            from: "Ik wil graag eten. Enter. Ik wil graag drinken. Enter.", language: .dutch
        )
        #expect(result.shouldPressEnter)
        #expect(result.text == "Ik wil graag eten. Ik wil graag drinken")
    }

    @Test func bareEnterEmbeddedInALongerClauseDoesNotMatch() {
        // Not an isolated clause — must not fire on every mention of "enter".
        let text = "Ik ga de enter toets gebruiken om door te gaan"
        let result = EnterCommandDetector.extract(from: text, language: .dutch)
        #expect(!result.shouldPressEnter)
        #expect(result.text == text)
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageDetectsBareEnterToo() {
        let result = EnterCommandDetector.extract(from: "Klaar. Enter.", language: .unknown)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Klaar")
    }

    @Test func otherLanguageSkipsDetectionEntirely() {
        let text = "Bitte drücken Sie die Eingabetaste"
        let result = EnterCommandDetector.extract(from: text, language: .other)
        #expect(!result.shouldPressEnter)
        #expect(result.text == text)
    }
}
