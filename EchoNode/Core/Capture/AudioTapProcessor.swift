import AVFoundation
import Synchronization

/// Converts raw input-tap buffers to 16 kHz mono Float32 and accumulates
/// the samples until the recording is drained.
///
/// Runs on the audio tap thread, deliberately off the main actor.
/// `@unchecked Sendable` is sound because the converter is only touched from
/// the engine's serial tap callback, and everything that crosses threads
/// (samples, level) sits behind a `Mutex`.
final nonisolated class AudioTapProcessor: @unchecked Sendable {
    /// What both ASR backends and Silero VAD expect.
    static let targetSampleRate: Double = 16000

    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    /// Room for about a minute up front, so a typical dictation never grows
    /// (and copies) the accumulator from inside the tap callback.
    private static let initialAccumulatorCapacity = 60 * Int(targetSampleRate)

    private let samples: Mutex<[Float]>
    private let silence = Mutex(SilentInputDetector())
    /// Reused across callbacks; replaced only when a larger tap buffer needs
    /// more room. Confined to the serial tap callback like `converter`.
    private var converted: AVAudioPCMBuffer?
    /// Live consumer for streaming transcription — invoked with the
    /// same converted 16 kHz chunk the accumulator receives, right on the
    /// tap thread. Purely additive: `nil` (the non-streaming default)
    /// leaves this file's existing accumulation behavior untouched. `[Float]`
    /// is a plain value type, so handing a chunk to this closure has none of
    /// the Swift 6 sending-checker concerns a class-typed buffer would.
    private let onSamples: (@Sendable ([Float]) -> Void)?

    init?(inputFormat: AVAudioFormat, onSamples: (@Sendable ([Float]) -> Void)? = nil) {
        guard
            inputFormat.sampleRate > 0,
            inputFormat.channelCount > 0,
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.targetSampleRate,
                channels: 1,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        else { return nil }
        self.targetFormat = targetFormat
        self.converter = converter
        self.onSamples = onSamples
        var initial: [Float] = []
        initial.reserveCapacity(Self.initialAccumulatorCapacity)
        samples = Mutex(initial)
    }

    /// Converts one tap buffer and appends it; returns the buffer's RMS level
    /// so the caller can publish it for metering. Tap thread only.
    func process(_ buffer: AVAudioPCMBuffer) -> Float {
        #if DEBUG
            if buffer.frameLength > 0 {
                LatencySignposts.firstSample()
            }
        #endif
        noteSilence(of: buffer)
        let headroom: AVAudioFrameCount = 16
        let ratio = Self.targetSampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + headroom
        let converted: AVAudioPCMBuffer
        if let reusable = self.converted, reusable.frameCapacity >= capacity {
            converted = reusable
        } else if let allocated = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) {
            self.converted = allocated
            converted = allocated
        } else {
            return 0
        }
        converted.frameLength = 0

        // Single-buffer streaming conversion: hand the tap buffer over once,
        // then report "no data yet" so the converter stays primed for the
        // next tap callback instead of flushing its resampler state.
        var bufferConsumed = false
        var conversionError: NSError?
        converter.convert(to: converted, error: &conversionError) { _, status in
            if bufferConsumed {
                status.pointee = .noDataNow
                return nil
            }
            bufferConsumed = true
            status.pointee = .haveData
            return buffer
        }
        if let conversionError {
            Log.audio.error("Audio conversion failed: \(conversionError.localizedDescription, privacy: .public)")
            return 0
        }

        guard let chunk = accumulate(converted) else { return 0 }
        return AudioLevel.rms(of: chunk)
    }

    /// Ends the stream: the resampler still holds the last few samples it was
    /// waiting on, and this delivers them to the accumulator and the live
    /// consumer like any other chunk. Call it once the tap is removed and no
    /// `process` can run again, before `drain()`.
    func finish() {
        guard let tail = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 4096) else { return }
        var conversionError: NSError?
        converter.convert(to: tail, error: &conversionError) { _, status in
            status.pointee = .endOfStream
            return nil
        }
        if let conversionError {
            Log.audio.error("Audio conversion failed: \(conversionError.localizedDescription, privacy: .public)")
            return
        }
        accumulate(tail)
    }

    /// Appends a converted buffer's samples and passes them on; returns them,
    /// or `nil` if the buffer holds none.
    @discardableResult
    private func accumulate(_ converted: AVAudioPCMBuffer) -> [Float]? {
        guard let channel = converted.floatChannelData?[0], converted.frameLength > 0 else { return nil }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
        samples.withLock { $0.append(contentsOf: chunk) }
        onSamples?(chunk)
        return chunk
    }

    /// Measures the device's own samples, before the converter's start-up
    /// output (which differs from its input even for a constant signal) can
    /// reach them. The span is taken per channel and the widest one kept: a
    /// span across channels would read two different constant offsets as signal.
    /// Formats outside Float32, Float64, Int16 and Int32 are never measured, so
    /// they never warn.
    private func noteSilence(of buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let stride = buffer.stride
        var widest: Float = 0
        for channel in 0 ..< Int(buffer.format.channelCount) {
            let span: Float
            if let data = buffer.floatChannelData {
                let (low, high) = Self.extremes(of: data[channel], frames: frames, stride: stride)
                span = high - low
            } else if let data = buffer.int16ChannelData {
                let (low, high) = Self.extremes(of: data[channel], frames: frames, stride: stride)
                span = (Float(high) - Float(low)) / 32768
            } else if let data = buffer.int32ChannelData {
                let (low, high) = Self.extremes(of: data[channel], frames: frames, stride: stride)
                span = (Float(high) - Float(low)) / 2_147_483_648
            } else if buffer.format.commonFormat == .pcmFormatFloat64 {
                guard let measured = Self.float64Span(of: buffer, channel: channel) else { return }
                span = measured
            } else {
                return
            }
            widest = max(widest, span)
        }
        let duration = Double(frames) / buffer.format.sampleRate
        silence.withLock { $0.ingest(span: widest, duration: duration) }
    }

    /// `AVAudioPCMBuffer` has no typed channel view of 64-bit float, so this
    /// reads the buffer list directly.
    private static func float64Span(of buffer: AVAudioPCMBuffer, channel: Int) -> Float? {
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let interleaved = buffer.format.isInterleaved
        guard let raw = list[interleaved ? 0 : channel].mData else { return nil }
        let first = raw.assumingMemoryBound(to: Double.self) + (interleaved ? channel : 0)
        let (low, high) = extremes(of: first, frames: Int(buffer.frameLength), stride: buffer.stride)
        return Float(high) - Float(low)
    }

    /// Lowest and highest sample of one channel; `stride` steps over the other
    /// channels' samples in an interleaved buffer.
    private static func extremes<Sample: Comparable>(
        of samples: UnsafePointer<Sample>, frames: Int, stride: Int
    ) -> (low: Sample, high: Sample) {
        var low = samples[0]
        var high = low
        var index = stride
        for _ in 1 ..< frames {
            let sample = samples[index]
            if sample < low {
                low = sample
            }
            if sample > high {
                high = sample
            }
            index += stride
        }
        return (low, high)
    }

    /// True once the recording's first second held nothing but silence and no
    /// signal has arrived since. Safe from any thread.
    var inputIsSilent: Bool {
        silence.withLock { $0.isSilent }
    }

    /// A copy of part of what has been accumulated, without disturbing it.
    /// The destination is allocated before the lock is taken, so the tap thread
    /// (which appends under the same lock) only ever waits for a plain copy.
    /// A range past what has been captured is clipped.
    func accumulated(in range: Range<Int>) -> [Float] {
        var copy = [Float](repeating: 0, count: max(0, range.count))
        let copied = samples.withLock { accumulated -> Int in
            let available = min(range.upperBound, accumulated.count) - range.lowerBound
            guard available > 0 else { return 0 }
            copy.withUnsafeMutableBufferPointer { destination in
                accumulated.withUnsafeBufferPointer { source in
                    destination.baseAddress?.update(from: source.baseAddress! + range.lowerBound, count: available)
                }
            }
            return available
        }
        if copied < copy.count {
            copy.removeLast(copy.count - max(0, copied))
        }
        return copy
    }

    /// Returns everything captured so far and resets the accumulator.
    func drain() -> [Float] {
        samples.withLock { accumulated in
            let all = accumulated
            accumulated = []
            return all
        }
    }
}
