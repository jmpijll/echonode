@testable import EchoNode
import Testing

struct SpeechClipperTests {
    @Test func noRangesMeansNoSpeech() {
        #expect(SpeechClipper.speechSpan(from: [], totalSamples: 16000) == nil)
    }

    @Test func emptyRecordingMeansNoSpeech() {
        #expect(SpeechClipper.speechSpan(from: [0 ..< 100], totalSamples: 0) == nil)
    }

    @Test func singleRangeIsItsOwnSpan() {
        #expect(SpeechClipper.speechSpan(from: [1000 ..< 5000], totalSamples: 16000) == 1000 ..< 5000)
    }

    @Test func spanPreservesInternalPauses() {
        // Two utterances with a pause between them: the span covers both and
        // the silence in the middle, trimming only the outer silence.
        let span = SpeechClipper.speechSpan(from: [1000 ..< 4000, 12000 ..< 15000], totalSamples: 16000)
        #expect(span == 1000 ..< 15000)
    }

    @Test func unorderedRangesStillYieldTheFullSpan() {
        let span = SpeechClipper.speechSpan(from: [12000 ..< 15000, 1000 ..< 4000], totalSamples: 16000)
        #expect(span == 1000 ..< 15000)
    }

    @Test func rangesAreClampedToTheRecording() {
        let span = SpeechClipper.speechSpan(from: [0 ..< 99999], totalSamples: 16000)
        #expect(span == 0 ..< 16000)
    }

    @Test func rangesEntirelyOutsideTheRecordingAreIgnored() {
        #expect(SpeechClipper.speechSpan(from: [20000 ..< 30000], totalSamples: 16000) == nil)
    }
}
