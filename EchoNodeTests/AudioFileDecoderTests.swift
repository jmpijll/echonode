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
}
