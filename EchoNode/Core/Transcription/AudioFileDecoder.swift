import AVFoundation

nonisolated enum AudioFileDecodingError: Error, LocalizedError, Equatable {
    case unreadable
    /// The file is longer than the decoder's explicit sample budget.
    case fileTooLong
    /// The file stops before the duration its header advertises.
    case truncated

    var errorDescription: String? {
        switch self {
        case .unreadable:
            String(localized: "Could not read this as an audio file. Check that it's a supported format and try again.")
        case .fileTooLong:
            String(localized: "This audio file is longer than two hours. Choose a shorter recording.")
        case .truncated:
            String(
                localized:
                "This audio file ends before its stated length, so it may be incomplete. Try another copy of the file."
            )
        }
    }
}

/// One decoded audio file: 16 kHz mono Float32 samples (the format every
/// transcription engine expects) plus the source's real duration,
/// for the History entry.
nonisolated struct DecodedAudioFile {
    let samples: [Float]
    let duration: TimeInterval
}

/// Decodes an arbitrary audio file (mp3, wav, m4a, aac, …) for file
/// transcription — deliberately a one-shot read, unlike
/// `AudioTapProcessor` (built for repeated realtime tap callbacks on a
/// live capture).
///
/// The source is read and converted in fixed-size chunks through one primed
/// converter, so only one chunk of source audio is ever resident; the result
/// is the full 16 kHz mono array the engines take. Runs off the main actor
/// and checks for cancellation between chunks.
nonisolated enum AudioFileDecoder {
    /// Source frames read per step (~1.5 s at 44.1 kHz).
    static let defaultChunkFrames: AVAudioFrameCount = 1 << 16

    /// The decoder's output budget: two hours at the target rate. A longer
    /// file is refused before any large array is allocated, and the streaming
    /// loop enforces the same bound even when a header understates its length.
    static let defaultMaximumDuration: TimeInterval = 2 * 60 * 60

    /// Upper bound on the up-front output reservation, so a header that
    /// claims an absurd length can't trigger a huge allocation before a
    /// single frame has been read.
    fileprivate static let maxReservedSamples = 1 << 26

    @concurrent
    static func decode(
        fileURL: URL, chunkFrames: AVAudioFrameCount = defaultChunkFrames,
        maximumDuration: TimeInterval = defaultMaximumDuration
    ) async throws -> DecodedAudioFile {
        let pipeline = try Pipeline(fileURL: fileURL, chunkFrames: chunkFrames, maximumDuration: maximumDuration)
        var samples: [Float] = []
        samples.reserveCapacity(pipeline.expectedOutputSamples)
        while pipeline.hasMoreInput {
            try Task.checkCancellation()
            guard try pipeline.convertNextChunk(appendingTo: &samples) else { break }
        }
        try pipeline.flush(appendingTo: &samples)
        guard !samples.isEmpty else { throw AudioFileDecodingError.unreadable }
        return DecodedAudioFile(samples: samples, duration: pipeline.duration)
    }

    /// One file, one converter, and the two buffers reused for every chunk.
    private struct Pipeline {
        let file: AVAudioFile
        let converter: AVAudioConverter
        let sourceBuffer: AVAudioPCMBuffer
        let convertedBuffer: AVAudioPCMBuffer
        let chunkFrames: AVAudioFrameCount
        let duration: TimeInterval
        let expectedOutputSamples: Int
        let maximumSamples: Int

        init(fileURL: URL, chunkFrames: AVAudioFrameCount, maximumDuration: TimeInterval) throws {
            guard chunkFrames > 0, maximumDuration.isFinite, maximumDuration > 0 else {
                throw AudioFileDecodingError.unreadable
            }
            guard let file = try? AVAudioFile(forReading: fileURL), file.length > 0 else {
                throw AudioFileDecodingError.unreadable
            }
            let sourceFormat = file.processingFormat
            let sourceRate = sourceFormat.sampleRate
            guard sourceRate.isFinite, sourceRate > 0 else {
                throw AudioFileDecodingError.unreadable
            }
            // Refuse by the advertised duration before reserving the output
            // array (and again per chunk below if the header lied).
            let advertised = Double(file.length) / sourceRate
            guard advertised.isFinite else { throw AudioFileDecodingError.unreadable }
            guard advertised <= maximumDuration else { throw AudioFileDecodingError.fileTooLong }
            let maximumSamples = Int((maximumDuration * AudioTapProcessor.targetSampleRate).rounded(.down))
            guard maximumSamples > 0 else { throw AudioFileDecodingError.fileTooLong }

            let ratio = AudioTapProcessor.targetSampleRate / sourceRate
            let outputCapacity = (Double(chunkFrames) * ratio).rounded(.up) + 1024
            guard outputCapacity.isFinite, outputCapacity < Double(UInt32.max),
                  let targetFormat = AVAudioFormat(
                      commonFormat: .pcmFormatFloat32,
                      sampleRate: AudioTapProcessor.targetSampleRate,
                      channels: 1,
                      interleaved: false
                  ),
                  let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
                  let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkFrames),
                  let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: AVAudioFrameCount(outputCapacity))
            else { throw AudioFileDecodingError.unreadable }

            self.file = file
            self.converter = converter
            self.sourceBuffer = sourceBuffer
            self.convertedBuffer = convertedBuffer
            self.chunkFrames = chunkFrames
            self.maximumSamples = maximumSamples
            duration = advertised
            let expected = (advertised * AudioTapProcessor.targetSampleRate).rounded(.up)
            expectedOutputSamples = expected.isFinite
                ? Int(min(expected, Double(AudioFileDecoder.maxReservedSamples), Double(maximumSamples)))
                : 0
        }

        var hasMoreInput: Bool {
            file.framePosition < file.length
        }

        /// Returns `false` when the file stops yielding frames before its
        /// declared length (a truncated file), so the caller can't spin.
        func convertNextChunk(appendingTo samples: inout [Float]) throws -> Bool {
            let frames = AVAudioFrameCount(min(Int64(chunkFrames), file.length - file.framePosition))
            do {
                try file.read(into: sourceBuffer, frameCount: frames)
            } catch {
                // A read that fails after some audio was decoded is the tail
                // going missing; before that it is a file we can't read at all.
                throw file.framePosition > 0 ? AudioFileDecodingError.truncated : AudioFileDecodingError.unreadable
            }
            guard sourceBuffer.frameLength > 0 else {
                // A zero-frame read while the header still advertises more
                // audio is a truncated file, not a normal end of stream.
                if file.framePosition < file.length {
                    throw AudioFileDecodingError.truncated
                }
                return false
            }

            // Hand the chunk over once, then report "no data yet" so the
            // converter keeps its resampler state primed for the next chunk
            // — the same streaming shape `AudioTapProcessor` uses.
            var chunkConsumed = false
            var conversionError: NSError?
            converter.convert(to: convertedBuffer, error: &conversionError) { _, status in
                if chunkConsumed {
                    status.pointee = .noDataNow
                    return nil
                }
                chunkConsumed = true
                status.pointee = .haveData
                return sourceBuffer
            }
            guard conversionError == nil else { throw AudioFileDecodingError.unreadable }
            try appendConverted(to: &samples)
            return true
        }

        /// Drains whatever the resampler still holds at end of stream.
        func flush(appendingTo samples: inout [Float]) throws {
            var flushError: NSError?
            converter.convert(to: convertedBuffer, error: &flushError) { _, status in
                status.pointee = .endOfStream
                return nil
            }
            guard flushError == nil else { throw AudioFileDecodingError.unreadable }
            try appendConverted(to: &samples)
        }

        private func appendConverted(to samples: inout [Float]) throws {
            guard let channel = convertedBuffer.floatChannelData?[0], convertedBuffer.frameLength > 0 else { return }
            let count = Int(convertedBuffer.frameLength)
            guard samples.count + count <= maximumSamples else { throw AudioFileDecodingError.fileTooLong }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        }
    }
}
