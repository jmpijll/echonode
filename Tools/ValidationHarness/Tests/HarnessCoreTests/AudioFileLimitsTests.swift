import AVFoundation
import Foundation
@testable import HarnessCore
import Testing

/// The audio loader's checked limits: a corrupt, empty or wrong file must fail
/// with a typed diagnostic before any buffer is allocated, instead of trapping
/// on an `AVAudioFrameCount` conversion or asking for an unbounded allocation.
/// These run offline — no models, no audio files, no network, no permissions.
struct AudioFileLimitsTests {
    @Test func aRepresentativeClipIsAccepted() throws {
        // 30 s of 48 kHz input, and 6 s at the harness's 16 kHz rate.
        #expect(try AudioFileLimits.frameCapacity(length: 1_440_000, sampleRate: 48000) == 1_440_000)
        #expect(try AudioFileLimits.frameCapacity(length: 96000, sampleRate: sampleRate) == 96000)
    }

    @Test func exactlyTheMaximumDurationIsAccepted() throws {
        let frames = AVAudioFramePosition(AudioFileLimits.maximumDuration * sampleRate)
        #expect(try AudioFileLimits.frameCapacity(length: frames, sampleRate: sampleRate) == AVAudioFrameCount(frames))
        #expect(try AudioFileLimits.outputCapacity(seconds: AudioFileLimits.maximumDuration) == AVAudioFrameCount(frames))
    }

    @Test func anEmptyFileIsRejected() {
        #expect(throws: AudioFileLimit.emptyFile) {
            try AudioFileLimits.frameCapacity(length: 0, sampleRate: sampleRate)
        }
    }

    @Test func aNegativeFrameCountIsRejected() {
        #expect(throws: AudioFileLimit.negativeFrameCount(-1)) {
            try AudioFileLimits.frameCapacity(length: -1, sampleRate: sampleRate)
        }
    }

    @Test func aNonFiniteOrZeroSampleRateIsRejected() {
        for rate in [Double.nan, .infinity, -.infinity, 0, -48000] {
            #expect(throws: AudioFileLimit.self) {
                try AudioFileLimits.frameCapacity(length: 96000, sampleRate: rate)
            }
        }
    }

    @Test func anOversizedFileIsRejected() {
        let tooLong = AVAudioFramePosition((AudioFileLimits.maximumDuration + 1) * sampleRate)
        #expect(throws: AudioFileLimit.self) {
            try AudioFileLimits.frameCapacity(length: tooLong, sampleRate: sampleRate)
        }
        #expect(throws: AudioFileLimit.self) {
            try AudioFileLimits.outputCapacity(seconds: AudioFileLimits.maximumDuration + 1)
        }
    }

    @Test func aFrameCountBeyondAVAudioFrameCountIsRejected() {
        // Finite and only 5 s long, but not representable as a buffer capacity.
        #expect(throws: AudioFileLimit.unrepresentableFrameCount(5_000_000_000)) {
            try AudioFileLimits.frameCapacity(length: 5_000_000_000, sampleRate: 1_000_000_000)
        }
    }

    @Test func theLimitsReportWhatWasWrong() {
        let tooLong = AudioFileLimit.tooLong(seconds: 4000, maximum: AudioFileLimits.maximumDuration)
        #expect(tooLong.description.contains("4000.0"))
        #expect(tooLong.description.contains("1800"))
    }

    @Test func outputCapacityCoversTheConvertedDurationAtTheHarnessRate() throws {
        // 30 s at 44.1 kHz converts to 480,000 frames at 16 kHz.
        #expect(try AudioFileLimits.outputCapacity(seconds: 30) == 480_000)
    }
}
