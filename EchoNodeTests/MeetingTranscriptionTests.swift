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
            tokenTimings: [token("hello", 0), token(" action", 2), token(" item", 3)]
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

    @Test func untimedAanDoesNotConsumeTheStartOfAandacht() throws {
        let transcript = Transcript(text: "aan aandacht", tokenTimings: [token(" aan", 1), token("dacht", 1.5)])
        for engine in TranscriptionEngineKind.allCases {
            let words = try MeetingTranscription.timedWords(from: transcript, engine: engine)
            #expect(words.map(\.text) == ["aan", "aandacht"])
            #expect(words[0].start == nil)
            #expect(words[1].start == 1)
            let lines = SpeakerTranscript.merge(words: words, turns: [MeetingSpeakerTurn(speaker: "S1", start: 1, end: 2)])
            #expect(lines.map(\.speaker) == [nil, "S1"])
        }
    }

    @Test func untimedBahnDoesNotConsumeTheEndOfStrassenbahn() throws {
        let transcript = Transcript(text: "Bahn Straßenbahn", tokenTimings: [token("▁Straßen", 1), token("bahn", 1.5)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .parakeetUltra)
        #expect(words.map(\.text) == ["Bahn", "Straßenbahn"])
        #expect(words[0].start == nil)
        #expect(words[1].start == 1)
    }

    @Test func repeatedWordsUseTheLongestMonotonicAlignment() throws {
        let transcript = Transcript(text: "we go we", tokenTimings: [token("▁go", 1), token("▁we", 2)])
        let words = try MeetingTranscription.timedWords(from: transcript, engine: .nemotronStreaming)
        #expect(words.map(\.text) == ["we", "go", "we"])
        #expect(words[0].start == nil)
        #expect(words[1].start == 1)
        #expect(words[2].start == 2)
    }

    @Test func pathologicalRepetitionKeepsAlignmentBounded() {
        let words = Array(repeating: "we", count: 1001)
        let matches = MeetingWordAlignment.align(transcript: words, timed: words)
        #expect(matches == words.indices.map { Optional($0) })
    }

    @Test func missingTimeRangeIsNotAttributed() throws {
        let timing = TokenTiming(token: "hello", tokenId: 1, startTime: 0, endTime: 0, confidence: 1)
        let words = try MeetingTranscription.timedWords(from: Transcript(text: "hello", tokenTimings: [timing]), engine: .appleSpeech)
        #expect(words[0].start == nil)
    }

    @Test func symbolsAndSpacingArePreserved() throws {
        let transcript = Transcript(text: "Hello, C++ world!", tokenTimings: [token("Hello", 0), token(" C", 1), token(" world", 2)])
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
