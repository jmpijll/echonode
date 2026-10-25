@testable import EchoNode
import Foundation
import Testing

private struct FakeVAD: VoiceActivityDetecting {
    enum Behavior {
        case ranges([Range<Int>])
        case failure
    }

    struct Failure: Error {}

    let behavior: Behavior
    /// Records the `whisperMode` of each call, so tests can see what was forwarded.
    let whisperModes = WhisperModeLog()

    final class WhisperModeLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Bool] = []

        var all: [Bool] {
            lock.withLock { values }
        }

        func append(_ value: Bool) {
            lock.withLock { values.append(value) }
        }
    }

    func speechRanges(in samples: [Float], whisperMode: Bool) async throws -> [Range<Int>] {
        whisperModes.append(whisperMode)
        switch behavior {
        case let .ranges(ranges): return ranges
        case .failure: throw Failure()
        }
    }
}

struct SpeechTrimmingTests {
    /// Each sample holds its own index, so a trimmed result identifies exactly which slice survived.
    private let samples = (0 ..< 100).map(Float.init)

    @Test func keepsOnlyTheSpanFromFirstToLastSpeech() async {
        let vad = FakeVAD(behavior: .ranges([20 ..< 30, 60 ..< 70]))

        let trimmed = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: false)

        #expect(trimmed == Array(samples[20 ..< 70]))
    }

    @Test func noDetectedSpeechMeansNil() async {
        let vad = FakeVAD(behavior: .ranges([]))

        #expect(await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: false) == nil)
    }

    @Test func rangesOutsideTheRecordingAreSilence() async {
        let vad = FakeVAD(behavior: .ranges([500 ..< 600]))

        #expect(await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: false) == nil)
    }

    @Test func anEmptyRecordingIsSilence() async {
        let vad = FakeVAD(behavior: .ranges([0 ..< 10]))

        #expect(await SpeechTrimming.trimmedSpeech(in: [], using: vad, whisperMode: false) == nil)
    }

    @Test func aFailingDetectorKeepsTheWholeRecording() async {
        let vad = FakeVAD(behavior: .failure)

        let trimmed = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: false)

        #expect(trimmed == samples)
    }

    @Test func aFailingDetectorOnAnEmptyRecordingIsStillSilence() async {
        let vad = FakeVAD(behavior: .failure)

        #expect(await SpeechTrimming.trimmedSpeech(in: [], using: vad, whisperMode: false) == nil)
    }

    @Test(arguments: [true, false])
    func forwardsWhisperModeToTheDetector(whisperMode: Bool) async {
        let vad = FakeVAD(behavior: .ranges([0 ..< 50]))

        _ = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: whisperMode)

        #expect(vad.whisperModes.all == [whisperMode])
    }

    @Test func maximumRecordingDurationIsTwentyMinutes() {
        #expect(SpeechTrimming.maximumRecordingDuration == 20 * 60)
    }
}
