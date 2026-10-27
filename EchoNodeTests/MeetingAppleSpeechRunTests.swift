@testable import EchoNode
import FluidAudio
import Testing

/// Run text and time ranges captured from offline Apple Speech recognition of synthesized speech.
struct MeetingAppleSpeechRunTests {
    private struct Run {
        let text: String
        let start: Double
        let end: Double

        init(_ text: String, _ start: Double, _ end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    @Test func englishRunsRetainSpeakerAttribution() throws {
        let runs: [Run] = [
            Run("We ", 0, 0.15), Run("should ", 0.15, 0.33), Run("schedule ", 0.33, 0.75), Run("the ", 0.75, 0.87),
            Run("next ", 0.87, 1.2), Run("meeting ", 1.2, 1.53), Run("and ", 1.53, 1.65), Run("review ", 1.65, 2.01),
            Run("the ", 2.01, 2.19), Run("action ", 2.19, 2.55), Run("items ", 2.55, 2.91), Run("with ", 2.91, 3.09),
            Run("the ", 3.09, 3.21), Run("team", 3.21, 3.69)
        ]
        #expect(try attributedWords(runs) == 14)
    }

    @Test func dutchRunsRetainSpeakerAttribution() throws {
        let runs: [Run] = [
            Run("We ", 0, 0.12), Run("moeten ", 0.12, 0.39), Run("de ", 0.39, 0.48), Run("volgende ", 0.48, 0.9),
            Run("vergadering ", 0.9, 1.56), Run("plannen ", 1.56, 1.92), Run("en ", 1.92, 2.01), Run("de ", 2.01, 2.19),
            Run("actiepunten ", 2.19, 2.76), Run("met ", 2.76, 2.91), Run("de ", 2.91, 3), Run("team ", 3, 3.21),
            Run("bespreken", 3.21, 3.93)
        ]
        #expect(try attributedWords(runs) == 13)
    }

    @Test func untimedPunctuationDoesNotEraseLexicalTiming() throws {
        let transcript = Transcript(text: "Hello.", tokenTimings: [timing("Hello", 0, 0.5), timing(".", 0.5, 0.5)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .appleSpeech)
        #expect(words == [MeetingWord(text: "Hello.", start: 0, end: 0.5)])
        let lines = SpeakerTranscript.merge(words: words, turns: [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)])
        #expect(lines.first?.speaker == "S1")
    }

    @Test func untimedLexicalContinuationRemainsUnattributed() throws {
        let transcript = Transcript(text: "Hello", tokenTimings: [timing("Hel", 0, 0.5), timing("lo", 0.5, 0.5)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .appleSpeech)
        #expect(words == [MeetingWord(text: "Hello", start: nil, end: nil)])
    }

    @Test func untimedLeadingPunctuationDoesNotEraseLaterWordTiming() throws {
        let transcript = Transcript(text: "“Hello", tokenTimings: [timing("“", 0, 0), timing("Hello", 0, 0.5)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .appleSpeech)
        #expect(words == [MeetingWord(text: "“Hello", start: 0, end: 0.5)])
    }

    private func attributedWords(_ runs: [Run]) throws -> Int {
        let transcript = Transcript(
            text: runs.map(\.text).joined(),
            tokenTimings: runs.map { timing($0.text, $0.start, $0.end) }
        )
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .appleSpeech)
        let lines = SpeakerTranscript.merge(words: words, turns: [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 4)])
        #expect(words.count == runs.count)
        return lines.filter { $0.speaker == "S1" }.reduce(0) { $0 + $1.words.count }
    }

    private func timing(_ text: String, _ start: Double, _ end: Double) -> TokenTiming {
        TokenTiming(token: text, tokenId: 0, startTime: start, endTime: end, confidence: 1)
    }
}
