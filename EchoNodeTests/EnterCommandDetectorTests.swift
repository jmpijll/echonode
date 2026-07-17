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

    // MARK: - German (M21)

    @Test func detectsAndStripsGermanPressEnterPhrase() {
        let result = EnterCommandDetector.extract(from: "Liebes Team drücke enter", language: .german)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Liebes Team")
    }

    @Test func germanBareEnterIsNotTreatedAsACommand() {
        // No live-observed evidence for a bare-word pattern in German (M21,
        // unlike Dutch's empirically-justified case) — only the full phrase
        // counts.
        let result = EnterCommandDetector.extract(from: "Bitte alles fertig. Enter.", language: .german)
        #expect(!result.shouldPressEnter)
    }

    // MARK: - French (M21)

    @Test func detectsAndStripsFrenchPressEnterPhrase() {
        let result = EnterCommandDetector.extract(from: "Cher équipe appuie sur entrée", language: .french)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Cher équipe")
    }

    // MARK: - Spanish (M21)

    @Test func detectsAndStripsSpanishPressEnterPhrase() {
        let result = EnterCommandDetector.extract(from: "Equipo querido presiona intro", language: .spanish)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Equipo querido")
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageDetectsBareEnterToo() {
        let result = EnterCommandDetector.extract(from: "Klaar. Enter.", language: .unknown)
        #expect(result.shouldPressEnter)
        #expect(result.text == "Klaar")
    }

    @Test func unknownLanguageDoesNotDetectGermanPhrase() {
        // .unknown deliberately stays English+Dutch only (M21).
        let text = "Liebes Team drücke enter"
        let result = EnterCommandDetector.extract(from: text, language: .unknown)
        #expect(!result.shouldPressEnter)
        #expect(result.text == text)
    }

    @Test func otherLanguageSkipsDetectionEntirely() {
        let text = "Bitte drücken Sie die Eingabetaste"
        let result = EnterCommandDetector.extract(from: text, language: .other)
        #expect(!result.shouldPressEnter)
        #expect(result.text == text)
    }
}
