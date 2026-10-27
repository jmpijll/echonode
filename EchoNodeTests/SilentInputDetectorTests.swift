import AVFoundation
@testable import EchoNode
import Foundation
import Synchronization
import Testing

/// Feeds the detector sample buffers shaped like what a microphone delivers
/// in each situation, in tap-sized chunks.
struct SilentInputDetectorTests {
    private static let rate = Int(AudioTapProcessor.targetSampleRate)
    private static let chunk = 4096

    /// Amplitude of `decibels` below full scale.
    private static func amplitude(_ decibels: Float) -> Float {
        pow(10, decibels / 20)
    }

    /// Deterministic uniform noise with the given RMS (in dBFS).
    private static func noise(rmsDecibels: Float, count: Int, seed: UInt64 = 1) -> [Float] {
        var state = seed
        // Uniform in [-a, a] has RMS a / sqrt(3).
        let peak = amplitude(rmsDecibels) * Float(3).squareRoot()
        return (0 ..< count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Float(state >> 40) / Float(1 << 24)
            return (unit * 2 - 1) * peak
        }
    }

    /// A speech-like signal: a 150 Hz tone with a slow syllable envelope.
    private static func speech(rmsDecibels: Float, count: Int) -> [Float] {
        let peak = amplitude(rmsDecibels) * Float(2).squareRoot() / 0.7
        return (0 ..< count).map { index in
            let time = Float(index) / Float(rate)
            let envelope = 0.4 + 0.6 * abs(sin(2 * .pi * 3 * time))
            return peak * envelope * sin(2 * .pi * 150 * time)
        }
    }

    private static func feed(_ samples: [Float], into detector: inout SilentInputDetector) {
        var start = 0
        while start < samples.count {
            let end = min(start + chunk, samples.count)
            let piece = samples[start ..< end]
            detector.ingest(span: (piece.max() ?? 0) - (piece.min() ?? 0), duration: Double(piece.count) / Double(rate))
            start = end
        }
    }

    private func isSilent(after samples: [Float]) -> Bool {
        var detector = SilentInputDetector()
        Self.feed(samples, into: &detector)
        return detector.isSilent
    }

    @Test func digitalSilenceWarnsAfterTheGracePeriod() {
        #expect(isSilent(after: [Float](repeating: 0, count: Self.rate + Self.chunk)))
    }

    @Test func digitalSilenceDoesNotWarnBeforeTheGracePeriod() {
        #expect(!isSilent(after: [Float](repeating: 0, count: Self.rate / 2)))
    }

    @Test func oneLSBOfSixteenBitDitherCountsAsSilence() {
        let lsb: Float = 1 / 32768
        let dither = (0 ..< Self.rate * 2).map { $0.isMultiple(of: 2) ? lsb : -lsb }
        #expect(isSilent(after: dither))
    }

    @Test func aStuckDCOffsetCountsAsSilence() {
        #expect(isSilent(after: [Float](repeating: 0.02, count: Self.rate * 2)))
    }

    @Test func quietRoomNoiseIsNotSilence() {
        // A noise floor of -75 dBFS RMS, far below any audible room.
        #expect(!isSilent(after: Self.noise(rmsDecibels: -75, count: Self.rate * 2)))
    }

    @Test func whisperLevelSpeechIsNotSilence() {
        #expect(!isSilent(after: Self.speech(rmsDecibels: -45, count: Self.rate * 2)))
    }

    @Test func normalSpeechIsNotSilence() {
        #expect(!isSilent(after: Self.speech(rmsDecibels: -25, count: Self.rate * 2)))
    }

    @Test func signalArrivingAfterTheWarningClearsIt() {
        var detector = SilentInputDetector()
        Self.feed([Float](repeating: 0, count: Self.rate * 2), into: &detector)
        #expect(detector.isSilent)

        Self.feed(Self.speech(rmsDecibels: -30, count: Self.chunk), into: &detector)
        #expect(!detector.isSilent)
    }

    @Test func aPauseAfterRealSignalNeverWarns() {
        var detector = SilentInputDetector()
        Self.feed(Self.speech(rmsDecibels: -30, count: Self.chunk), into: &detector)
        Self.feed([Float](repeating: 0, count: Self.rate * 5), into: &detector)
        #expect(!detector.isSilent)
    }

    @Test func silenceThatEndsInsideTheGracePeriodNeverWarns() {
        var detector = SilentInputDetector()
        Self.feed([Float](repeating: 0, count: Self.rate / 2), into: &detector)
        Self.feed(Self.speech(rmsDecibels: -30, count: Self.chunk), into: &detector)
        Self.feed([Float](repeating: 0, count: Self.rate * 3), into: &detector)
        #expect(!detector.isSilent)
    }

    @Test func anEmptyChunkChangesNothing() {
        var detector = SilentInputDetector()
        Self.feed([], into: &detector)
        #expect(!detector.isSilent)
    }

    // MARK: - Through the tap processor

    /// A tap buffer of `value` on every frame, as a dead device would deliver.
    private func constantTapBuffer(_ value: Float, sampleRate: Double, frames: Int) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        try #require(buffer.floatChannelData).pointee.update(repeating: value, count: frames)
        return buffer
    }

    @Test(arguments: [16000.0, 44100.0, 48000.0, 96000.0], [0.0, 0.02])
    func theTapProcessorReportsADeadInputThroughTheRealConverter(sampleRate: Double, level: Double) throws {
        let first = try constantTapBuffer(Float(level), sampleRate: sampleRate, frames: 4096)
        let processor = try #require(AudioTapProcessor(inputFormat: first.format))
        let delivered = Mutex<[Float]>([])
        let observed = try #require(AudioTapProcessor(inputFormat: first.format) { chunk in
            delivered.withLock { $0.append(contentsOf: chunk) }
        })

        let buffers = Int((sampleRate / 4096).rounded(.up)) + 1
        for _ in 0 ..< buffers {
            _ = processor.process(first)
            _ = observed.process(first)
        }

        #expect(processor.inputIsSilent)
        // Measuring must not alter what is recorded: the accumulator and the
        // live consumer still see the converter's output, sample for sample.
        let recorded = observed.drain()
        #expect(delivered.withLock { $0 } == recorded)
        let expectedCount = Double(buffers * 4096) * 16000 / sampleRate
        #expect(abs(Double(recorded.count) - expectedCount) < 64)
        // After the converter's start-up transient the constant comes through.
        #expect(abs((recorded.last ?? 1) - Float(level)) < 1e-3)
    }

    @Test func theTapProcessorHearsASignalOnAMultiChannelDevice() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false))
        let processor = try #require(AudioTapProcessor(inputFormat: format))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let channels = try #require(buffer.floatChannelData)
        channels[0].update(repeating: 0, count: 4800)
        for index in 0 ..< 4800 {
            channels[1][index] = index.isMultiple(of: 2) ? 0.1 : -0.1
        }
        for _ in 0 ..< 12 {
            _ = processor.process(buffer)
        }
        #expect(!processor.inputIsSilent)
    }

    @Test func theWarningNamesTheMicrophone() {
        #expect(SilentInputWarning.message(deviceName: "Studio Mic 9000").contains("Studio Mic 9000"))
        #expect(!SilentInputWarning.message(deviceName: nil).isEmpty)
        #expect(!SilentInputWarning.message(deviceName: "").isEmpty)
    }
}
