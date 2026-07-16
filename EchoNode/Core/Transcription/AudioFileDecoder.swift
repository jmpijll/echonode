import AVFoundation

nonisolated enum AudioFileDecodingError: Error, LocalizedError {
    case unreadable

    var errorDescription: String? {
        switch self {
        case .unreadable:
            String(localized: "Could not read this as an audio file. Check that it's a supported format and try again.")
        }
    }
}

/// One decoded audio file: 16 kHz mono Float32 samples (the format every
/// transcription engine expects, ADR 0002) plus the source's real duration,
/// for the History entry.
nonisolated struct DecodedAudioFile {
    let samples: [Float]
    let duration: TimeInterval
}

/// Decodes an arbitrary audio file (mp3, wav, m4a, aac, …) for file
/// transcription (M17) — deliberately a one-shot, whole-file read, unlike
/// `AudioTapProcessor` (built for repeated realtime tap callbacks on a
/// live capture). Appropriate for a single "lite" file, not a design meant
/// to scale to hours-long audio: the whole file is held in memory at once.
nonisolated enum AudioFileDecoder {
    static func decode(fileURL: URL) throws -> DecodedAudioFile {
        guard let file = try? AVAudioFile(forReading: fileURL), file.length > 0 else {
            throw AudioFileDecodingError.unreadable
        }
        let sourceFormat = file.processingFormat
        let duration = Double(file.length) / sourceFormat.sampleRate

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioTapProcessor.targetSampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
        let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(file.length))
        else {
            throw AudioFileDecodingError.unreadable
        }

        do {
            try file.read(into: sourceBuffer)
        } catch {
            throw AudioFileDecodingError.unreadable
        }

        let ratio = AudioTapProcessor.targetSampleRate / sourceFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(sourceBuffer.frameLength) * ratio) + 16
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw AudioFileDecodingError.unreadable
        }

        // Single-buffer conversion — the whole file is already in
        // `sourceBuffer`, so (unlike `AudioTapProcessor`'s repeated-callback
        // use of this same converter API) there's no need to keep the
        // converter primed across multiple calls.
        var bufferConsumed = false
        var conversionError: NSError?
        converter.convert(to: convertedBuffer, error: &conversionError) { _, status in
            if bufferConsumed {
                status.pointee = .noDataNow
                return nil
            }
            bufferConsumed = true
            status.pointee = .haveData
            return sourceBuffer
        }
        guard conversionError == nil,
              let channel = convertedBuffer.floatChannelData?[0], convertedBuffer.frameLength > 0
        else {
            throw AudioFileDecodingError.unreadable
        }

        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(convertedBuffer.frameLength)))
        return DecodedAudioFile(samples: samples, duration: duration)
    }
}
