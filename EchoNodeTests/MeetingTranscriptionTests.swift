@testable import EchoNode
import FluidAudio
import Testing

struct MeetingTranscriptionTests {
    private func token(_ text: String, _ start: Double) -> TokenTiming {
        TokenTiming(token: text, tokenId: 1, startTime: start, endTime: start + 0.5, confidence: 1)
    }

    @Test func ultraUnknownMarkerDoesNotMergeNumbers() throws {
        let transcript = ParakeetTranscriptionEngine.strippingUnknownToken(
            text: "1000<unk>1300", tokenTimings: [token("▁1000", 0), token("<unk>", 0.5), token("1300", 1)]
        )
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .parakeetUltra)
        #expect(words.map(\.text) == ["1000", "1300"])
        let lines = SpeakerTranscript.merge(words: words, turns: [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 2)])
        let exported = MeetingDocument.render(lines: lines, notes: [], names: [:])
        #expect(exported.contains("1000 1300"))
    }

    @Test func nemotronLeakedMarkerInTimingsDoesNotDiscardTranscript() throws {
        let raw = "Hello<unk> world"
        let transcript = Transcript(
            text: NemotronArtifactFilter.stripLeakedTokens(raw),
            tokenTimings: [token("▁Hello", 0), token("<unk>", 0.5), token("▁world", 1)]
        )
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .nemotronStreaming)
        #expect(words.map(\.text) == ["Hello", "world"])
        #expect(words.allSatisfy { $0.start != nil })
    }

    @Test func untimedWordsRemainUnderUnknownSpeaker() throws {
        let transcript = Transcript(
            text: "hello untimed action item",
            tokenTimings: [token("hello", 0), token("action", 2), token("item", 3)]
        )
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .whisper)
        let lines = SpeakerTranscript.merge(words: words, turns: [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 4)])
        #expect(words.map(\.text) == ["hello", "untimed", "action", "item"])
        #expect(lines.map(\.speaker) == ["S1", nil, "S1"])
        #expect(lines[1].words == ["untimed"])
        #expect(lines[1].start == nil)
        let exported = MeetingDocument.render(lines: lines, notes: [], names: [:])
        #expect(exported.contains(String(localized: "Unknown speaker")))
        #expect(exported.contains(String(localized: "Some words could not be attributed to a speaker.")))
    }

    @Test func symbolsAndSpacingArePreserved() throws {
        let transcript = Transcript(text: "Hello, C++ world!", tokenTimings: [token("Hello", 0), token("C", 1), token("world", 2)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .whisper)
        #expect(words.map(\.text) == ["Hello,", "C++", "world!"])
        #expect(words.allSatisfy { $0.start != nil })
    }

    @Test func missingTimingsKeepEveryWord() throws {
        let transcript = Transcript(text: "no timings available")
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .whisper)
        #expect(words.map(\.text) == ["no", "timings", "available"])
        #expect(words.allSatisfy { $0.start == nil })
    }
}
