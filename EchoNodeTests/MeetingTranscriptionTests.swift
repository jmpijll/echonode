@testable import EchoNode
import FluidAudio
import Testing

struct MeetingTranscriptionTests {
    @Test func rejectsIncompleteTimingCoverage() throws {
        let timing = TokenTiming(token: "hello", tokenId: 1, startTime: 0, endTime: 1, confidence: 1)
        let transcript = Transcript(text: "hello untimed action item", tokenTimings: [timing])
        #expect(throws: MeetingTranscriptionError.incompleteTimings) {
            try MeetingTranscription.timedWords(from: transcript, engine: .whisper)
        }
    }

    @Test func rejectsMissingSymbols() {
        let timing = TokenTiming(token: "C", tokenId: 1, startTime: 0, endTime: 1, confidence: 1)
        let transcript = Transcript(text: "C++", tokenTimings: [timing])
        #expect(throws: MeetingTranscriptionError.incompleteTimings) {
            try MeetingTranscription.timedWords(from: transcript, engine: .whisper)
        }
    }

    @Test func acceptsSpacingDifferences() throws {
        let timings = [
            TokenTiming(token: "Hello,", tokenId: 1, startTime: 0, endTime: 1, confidence: 1),
            TokenTiming(token: " world!", tokenId: 2, startTime: 1, endTime: 2, confidence: 1)
        ]
        let transcript = Transcript(text: "Hello, world!", tokenTimings: timings)
        #expect(try MeetingTranscription.timedWords(from: transcript, engine: .whisper).count == 2)
    }
}
