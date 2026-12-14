import AVFoundation
@testable import EchoNode
import Testing

struct AudioFileDecoderTests {
    private func peak(_ samples: [Float]) -> Float {
        samples.map(abs).max() ?? 0
    }

    @Test func monoFileAtTheTargetRateRoundTripsItsSamples() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 16000, seconds: 1)

        let decoded = try await AudioFileDecoder.decode(fileURL: url)

        #expect(decoded.samples.count == 16000)
        #expect(abs(decoded.duration - 1) < 0.001)
        #expect(abs(peak(decoded.samples) - 0.5) < 0.01)
    }

    @Test func stereoFileIsDownmixedToMono() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 16000, channels: 2, seconds: 1)

        let decoded = try await AudioFileDecoder.decode(fileURL: url)

        #expect(decoded.samples.count == 16000)
        #expect(peak(decoded.samples) > 0.1)
        #expect(peak(decoded.samples) <= 1)
    }

    @Test func fileAtAnotherRateIsResampledToSixteenKilohertz() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 44100, seconds: 2)

        let decoded = try await AudioFileDecoder.decode(fileURL: url)

        #expect(abs(decoded.samples.count - 32000) <= 64)
        #expect(abs(decoded.duration - 2) < 0.001)
        #expect(abs(peak(decoded.samples) - 0.5) < 0.05)
    }

    /// The converter keeps resampler state across chunks and flushes it at
    /// the end, so chunking must not change the result.
    @Test func chunkedDecodeMatchesASingleChunkDecode() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 44100, seconds: 3, frequency: 300)

        let whole = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 1 << 22)
        let chunked = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 4096 + 7)

        #expect(abs(chunked.samples.count - whole.samples.count) <= 8)
        let compared = min(chunked.samples.count, whole.samples.count)
        var worst: Float = 0
        for index in 0 ..< compared {
            worst = max(worst, abs(chunked.samples[index] - whole.samples[index]))
        }
        #expect(worst < 0.02)
    }

    @Test func longFileSpanningManyChunksKeepsItsFullDuration() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 8000, seconds: 60)

        let decoded = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 8192)

        #expect(abs(decoded.samples.count - 960_000) <= 64)
        #expect(abs(decoded.duration - 60) < 0.001)
    }

    @Test func zeroLengthAudioFileIsUnreadable() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, seconds: 0)

        await #expect(throws: AudioFileDecodingError.self) {
            _ = try await AudioFileDecoder.decode(fileURL: url)
        }
    }

    @Test func emptyAndGarbageFilesAreUnreadable() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let empty = directory.appending(path: "empty.wav", directoryHint: .notDirectory)
        try Data().write(to: empty)
        let garbage = directory.appending(path: "garbage.mp3", directoryHint: .notDirectory)
        try Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: garbage)
        let missing = directory.appending(path: "missing.wav", directoryHint: .notDirectory)

        for url in [empty, garbage, missing] {
            await #expect(throws: AudioFileDecodingError.self) {
                _ = try await AudioFileDecoder.decode(fileURL: url)
            }
        }
    }

    @Test func zeroChunkSizeIsRejectedRatherThanLooping() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, seconds: 1)

        await #expect(throws: AudioFileDecodingError.self) {
            _ = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 0)
        }
    }

    @Test func aCancelledDecodeStopsWithCancellationError() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, sampleRate: 8000, seconds: 30)

        let task = Task { try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 1024) }
        task.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
    }

    @Test func aFileOverTheInjectedMaximumDurationIsRejectedBeforeDecoding() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, seconds: 2)

        await #expect(throws: AudioFileDecodingError.fileTooLong) {
            _ = try await AudioFileDecoder.decode(fileURL: url, maximumDuration: 1)
        }
    }

    @Test func aFileThatEndsBeforeItsDeclaredLengthIsReportedAsTruncated() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try writeCompressedTone(in: directory, seconds: 8)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = try #require(attributes[.size] as? NSNumber).intValue
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size - 1000))
        try handle.close()

        await #expect(throws: AudioFileDecodingError.truncated) {
            _ = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 4096)
        }
    }

    @Test func anIntactCompressedFileIsNotReportedAsTruncated() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try writeCompressedTone(in: directory, seconds: 8)

        let decoded = try await AudioFileDecoder.decode(fileURL: url, chunkFrames: 4096)

        #expect(decoded.samples.count > 16000 * 7)
        #expect(abs(decoded.duration - 8) < 0.01)
    }

    /// A container can understate its length. The loop must keep reading to the
    /// real end of stream so the incremental output budget still applies.
    @Test func aSourceThatUnderstatesItsLengthStillHitsTheSampleBudget() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let source = SyntheticAudioSource(format: format, advertisedFrames: 16000, actualFrames: 48000)

        await #expect(throws: AudioFileDecodingError.fileTooLong) {
            _ = try await AudioFileDecoder.decode(source: source, chunkFrames: 4096, maximumDuration: 2)
        }
    }

    /// Underreporting does not make a damaged packet look like clean EOF.
    @Test func anUnderreportedSourceThatThenFailsIsTruncatedNotCleanEOF() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let source = SyntheticAudioSource(
            format: format, advertisedFrames: 16000, actualFrames: 32000, failsAtEnd: true
        )

        await #expect(throws: AudioFileDecodingError.truncated) {
            _ = try await AudioFileDecoder.decode(source: source, chunkFrames: 4096, maximumDuration: 10)
        }
    }

    /// A clean EOF two seconds short of a minute-long file is a truncation,
    /// even though two seconds is well under five percent of the duration.
    @Test func aFileShortByMoreThanCodecPaddingIsTruncated() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let source = SyntheticAudioSource(format: format, advertisedFrames: 960_000, actualFrames: 928_000)

        await #expect(throws: AudioFileDecodingError.truncated) {
            _ = try await AudioFileDecoder.decode(source: source, chunkFrames: 4096, maximumDuration: 120)
        }
    }

    /// `maximumDuration * 16_000` is not finite here. The byte budget must cap
    /// it without trapping on `Int(...)`; a file inside that budget still decodes.
    @Test func anExtremeMaximumDurationClampsToTheByteBudget() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, seconds: 1)

        let decoded = try await AudioFileDecoder.decode(
            fileURL: url, chunkFrames: 1024, maximumDuration: .greatestFiniteMagnitude, maximumBytes: 64 * 1024
        )

        #expect(decoded.samples.count == 16000)
    }

    @Test func aTightByteBudgetRejectsAudioBeyondIt() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = try GeneratedAudioFile.writeTone(in: directory, seconds: 2)

        await #expect(throws: AudioFileDecodingError.fileTooLong) {
            _ = try await AudioFileDecoder.decode(
                fileURL: url, chunkFrames: 1024, maximumDuration: .greatestFiniteMagnitude, maximumBytes: 64 * 1024
            )
        }
    }

    /// AAC carries its duration in the container, so cutting the file's tail
    /// leaves a header that still advertises the full length. WAV's header is
    /// recomputed from the actual file size and cannot express that mismatch.
    private func writeCompressedTone(in directory: URL, seconds: Double) throws -> URL {
        let url = directory.appending(path: "tone.m4a", directoryHint: .notDirectory)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let totalFrames = Int(44100 * seconds)
        let step = 44100
        var written = 0
        while written < totalFrames {
            let frames = min(step, totalFrames - written)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let channel = try #require(buffer.floatChannelData)[0]
            for index in 0 ..< frames {
                channel[index] = 0.5 * Float(sin(2 * Double.pi * 440 * Double(written + index) / 44100))
            }
            try file.write(from: buffer)
            written += frames
        }
        return url
    }
}

/// Supplies a chosen number of frames while advertising another count.
private struct SyntheticReadFailure: Error {}

private final nonisolated class SyntheticAudioSource: AudioFileSource, @unchecked Sendable {
    private let format: AVAudioFormat
    private let availableFrames: Int
    private let failsAtEnd: Bool
    let length: AVAudioFramePosition
    private(set) var framePosition: AVAudioFramePosition = 0

    init(format: AVAudioFormat, advertisedFrames: Int, actualFrames: Int, failsAtEnd: Bool = false) {
        self.format = format
        length = AVAudioFramePosition(advertisedFrames)
        availableFrames = actualFrames
        self.failsAtEnd = failsAtEnd
    }

    var processingFormat: AVAudioFormat {
        format
    }

    func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws {
        let remaining = availableFrames - Int(framePosition)
        guard remaining > 0 else {
            if failsAtEnd {
                throw SyntheticReadFailure()
            }
            buffer.frameLength = 0
            return
        }
        let frames = min(Int(frameCount), remaining)
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0 ..< Int(format.channelCount) {
            if let data = buffer.floatChannelData?[channel] {
                data.update(repeating: 0.25, count: frames)
            }
        }
        framePosition += AVAudioFramePosition(frames)
    }
}
