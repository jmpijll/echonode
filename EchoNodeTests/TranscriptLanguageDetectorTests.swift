@testable import EchoNode
import Testing

/// M36. Real, deterministic, on-device `NaturalLanguage` calls — no ASR
/// model or network involved, so these exercise the actual recognizer
/// directly rather than a constructed fixture, unlike `ConfidenceHighlighterTests`
/// (which has no equivalent "just call the real thing" option available).
struct TranscriptLanguageDetectorTests {
    @Test func detectsEnglish() throws {
        let code = try #require(TranscriptLanguageDetector.detect("The quick brown fox jumps over the lazy dog near the riverbank."))
        #expect(code == "en")
    }

    @Test func detectsDutch() throws {
        let code = try #require(TranscriptLanguageDetector.detect("Dit is een test van de Nederlandse taalherkenning in EchoNode."))
        #expect(code == "nl")
    }

    @Test func emptyTextReturnsNil() {
        #expect(TranscriptLanguageDetector.detect("") == nil)
    }

    @Test func whitespaceOnlyTextReturnsNil() {
        #expect(TranscriptLanguageDetector.detect("   \n\t  ") == nil)
    }

    /// The language suggestion gates on a much higher confidence than
    /// `detect` does, so it needs the number, not just the yes/no.
    @Test func theHypothesisCarriesTheConfidenceBehindDetect() throws {
        let text = "Dit is een test van de Nederlandse taalherkenning in EchoNode."
        let hypothesis = try #require(TranscriptLanguageDetector.hypothesis(text))
        #expect(hypothesis.languageCode == "nl")
        #expect(hypothesis.confidence >= TranscriptLanguageDetector.minimumConfidence)
        #expect(hypothesis.confidence <= 1)
    }

    @Test func theHypothesisHasNothingForEmptyText() {
        #expect(TranscriptLanguageDetector.hypothesis("") == nil)
        #expect(TranscriptLanguageDetector.hypothesis("   \n\t  ") == nil)
    }
}
