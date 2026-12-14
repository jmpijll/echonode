import AudioToolbox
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

/// The read surface `AudioFileDecoder` needs. `AVAudioFile` is the production
/// implementation; the protocol exists so tests can supply a source whose
/// header advertises fewer frames than it actually yields.
nonisolated protocol AudioFileSource {
    var length: AVAudioFramePosition { get }
    var framePosition: AVAudioFramePosition { get }
    var processingFormat: AVAudioFormat { get }
    func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws
}

extension AVAudioFile: AudioFileSource {}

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

    /// Absolute decoded-audio budget. It also caps the sample count derived
    /// from a huge or non-finite `maximumDuration`, so no `Double` → `Int`
    /// conversion can overflow or ask for an unbounded array.
    static let defaultMaximumBytes = 512 * 1024 * 1024

    /// The decoded samples are `Float`, so the byte budget divides by four.
    static let bytesPerSample = MemoryLayout<Float>.size

    /// Upper bound on the up-front output reservation (64 MiB), so a header
    /// that claims an absurd length can't trigger a huge allocation before a
    /// single frame has been read. The array still grows as real audio arrives.
    fileprivate static let maxReservedSamples = 64 * 1024 * 1024 / MemoryLayout<Float>.size

    /// Compressed codecs commonly lose a few frames to priming and trailing
    /// padding. This is the largest accepted clean-EOF shortfall (at most
    /// 4096 source frames or 0.5 s, whichever is smaller).
    fileprivate static let maximumPaddingSourceFrames: Double = 4096

    @concurrent
    static func decode(
        fileURL: URL, chunkFrames: AVAudioFrameCount = defaultChunkFrames,
        maximumDuration: TimeInterval = defaultMaximumDuration, maximumBytes: Int = defaultMaximumBytes
    ) async throws -> DecodedAudioFile {
        guard let file = try? AVAudioFile(forReading: fileURL) else {
            throw AudioFileDecodingError.unreadable
        }
        return try await decode(
            source: file, chunkFrames: chunkFrames, maximumDuration: maximumDuration, maximumBytes: maximumBytes
        )
    }

    /// Shared decode loop. Reads to the decoder's real end of stream instead of
    /// stopping at `length`: a container's advertised length can be shorter
    /// than the frames it actually yields, and the output budget must still
    /// apply.
    static func decode(
        source: any AudioFileSource, chunkFrames: AVAudioFrameCount = defaultChunkFrames,
        maximumDuration: TimeInterval = defaultMaximumDuration, maximumBytes: Int = defaultMaximumBytes
    ) async throws -> DecodedAudioFile {
        let pipeline = try Pipeline(
            source: source, chunkFrames: chunkFrames, maximumDuration: maximumDuration, maximumBytes: maximumBytes
        )
        var samples: [Float] = []
        samples.reserveCapacity(pipeline.expectedOutputSamples)
        while true {
            try Task.checkCancellation()
            guard try pipeline.convertNextChunk(appendingTo: &samples) else { break }
        }
        try pipeline.flush(appendingTo: &samples)
        try pipeline.validateDecodedLength(samples.count)
        return DecodedAudioFile(samples: samples, duration: pipeline.duration)
    }

    /// One source, one converter, and the two buffers reused for every chunk.
    private struct Pipeline {
        let source: any AudioFileSource
        let converter: AVAudioConverter
        let sourceBuffer: AVAudioPCMBuffer
        let convertedBuffer: AVAudioPCMBuffer
        let chunkFrames: AVAudioFrameCount
        let duration: TimeInterval
        let expectedOutputSamples: Int
        let maximumSamples: Int
        let shortfallToleranceSamples: Int

        init(
            source: any AudioFileSource, chunkFrames: AVAudioFrameCount, maximumDuration: TimeInterval,
            maximumBytes: Int
        ) throws {
            guard chunkFrames > 0, maximumDuration > 0, !maximumDuration.isNaN, maximumBytes > 0 else {
                throw AudioFileDecodingError.unreadable
            }
            guard source.length > 0 else { throw AudioFileDecodingError.unreadable }
            let sourceFormat = source.processingFormat
            let sourceRate = sourceFormat.sampleRate
            guard sourceRate.isFinite, sourceRate > 0 else {
                throw AudioFileDecodingError.unreadable
            }

            // A huge or non-finite duration must not reach `Int(...)`. Cap the
            // sample budget by the byte budget (itself bounded by the hard
            // default), which also keeps the conversion inside `Int`.
            let byteSamples = min(
                maximumBytes / AudioFileDecoder.bytesPerSample,
                AudioFileDecoder.defaultMaximumBytes / AudioFileDecoder.bytesPerSample
            )
            guard byteSamples > 0 else { throw AudioFileDecodingError.fileTooLong }
            let durationSamples = maximumDuration * AudioTapProcessor.targetSampleRate
            let maximumSamples: Int = if durationSamples.isFinite, durationSamples < Double(byteSamples) {
                max(1, Int(durationSamples.rounded(.down)))
            } else {
                byteSamples
            }
            guard maximumSamples > 0 else { throw AudioFileDecodingError.fileTooLong }

            // Refuse by the advertised duration before reserving the output
            // array; the streaming loop enforces the same budget per chunk.
            let advertised = Double(source.length) / sourceRate
            guard advertised.isFinite else { throw AudioFileDecodingError.unreadable }
            guard advertised <= maximumDuration else { throw AudioFileDecodingError.fileTooLong }

            let ratio = AudioTapProcessor.targetSampleRate / sourceRate
            let outputCapacity = (Double(chunkFrames) * ratio).rounded(.up) + 1024
            let sourceFrameBytes = Int64(sourceFormat.streamDescription.pointee.mBytesPerFrame)
            let sourceBufferBytes = Double(chunkFrames) * Double(max(1, sourceFrameBytes))
            let convertedBufferBytes = outputCapacity * Double(AudioFileDecoder.bytesPerSample)
            guard outputCapacity.isFinite, outputCapacity < Double(UInt32.max),
                  sourceBufferBytes <= Double(maximumBytes), convertedBufferBytes <= Double(maximumBytes),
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

            self.source = source
            self.converter = converter
            self.sourceBuffer = sourceBuffer
            self.convertedBuffer = convertedBuffer
            self.chunkFrames = chunkFrames
            self.maximumSamples = maximumSamples
            duration = advertised
            let paddingSourceFrames = min(
                AudioFileDecoder.maximumPaddingSourceFrames, sourceRate * 0.5
            )
            shortfallToleranceSamples = Int((paddingSourceFrames * ratio).rounded(.up)) + 64
            let expected = (advertised * AudioTapProcessor.targetSampleRate).rounded(.up)
            expectedOutputSamples = expected.isFinite
                ? Int(min(expected, Double(AudioFileDecoder.maxReservedSamples), Double(maximumSamples)))
                : 0
        }

        /// Returns `false` at the decoder's real end of stream.
        func convertNextChunk(appendingTo samples: inout [Float]) throws -> Bool {
            do {
                // Deliberately not capped at `source.length`: some containers
                // understate it, and the output budget must see every frame.
                try source.read(into: sourceBuffer, frameCount: chunkFrames)
            } catch {
                let error = error as NSError
                // AVAudioFile's ExtAudioFile-backed read reports a clean end of
                // stream as `kAudioFileEndOfFileError` (or, in some contexts,
                // its generic ObjC error with code 0). A damaged-packet error
                // (typically `com.apple.coreaudio.avfaudio`) must not be treated
                // as EOF even when it occurs at or past `length`.
                if source.framePosition >= source.length, Self.isCleanEndOfStream(error) {
                    return false
                }
                // A read that fails after some audio was decoded is the tail
                // going missing; before that it is a file we can't read at all.
                throw source.framePosition > 0 ? AudioFileDecodingError.truncated : AudioFileDecodingError.unreadable
            }
            guard sourceBuffer.frameLength > 0 else { return false }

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

        /// Compressed codecs commonly decode a few frames fewer than their
        /// container length because it includes encoder priming or padding.
        /// Only a shortfall beyond that fixed allowance is a truncated file.
        func validateDecodedLength(_ count: Int) throws {
            guard count > 0 else { throw AudioFileDecodingError.truncated }
            let expected = duration * AudioTapProcessor.targetSampleRate
            guard expected.isFinite else { return }
            guard expected - Double(count) <= Double(shortfallToleranceSamples) else {
                throw AudioFileDecodingError.truncated
            }
        }

        /// End-of-stream conditions the ExtAudioFile-backed read reports. Any
        /// other error remains a real read failure, even at the advertised end.
        private static func isCleanEndOfStream(_ error: NSError) -> Bool {
            (error.domain == "Foundation._GenericObjCError" && error.code == 0)
                || (error.domain == NSOSStatusErrorDomain && error.code == Int(kAudioFileEndOfFileError))
        }

        private func appendConverted(to samples: inout [Float]) throws {
            guard let channel = convertedBuffer.floatChannelData?[0], convertedBuffer.frameLength > 0 else { return }
            let count = Int(convertedBuffer.frameLength)
            guard samples.count + count <= maximumSamples else { throw AudioFileDecodingError.fileTooLong }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        }
    }
}
