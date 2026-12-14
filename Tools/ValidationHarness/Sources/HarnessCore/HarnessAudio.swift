import AVFoundation
import Foundation

public let sampleRate: Double = 16000

/// The harness's sample rate is fixed, and so is the amount of audio it will
/// decode into memory: a corrupt or wrong file must fail with a diagnostic
/// instead of asking for an unbounded allocation or trapping on a
/// `AVAudioFrameCount` conversion.
public enum AudioFileLimit: Error, Equatable, CustomStringConvertible {
    case emptyFile
    case negativeFrameCount(Int64)
    case indeterminateDuration(String)
    case tooLong(seconds: Double, maximum: Double)
    case unrepresentableFrameCount(Int64)
    case invalidChannelCount(AVAudioChannelCount)
    case inputTooLarge(bytes: Int64, maximum: Int64)

    public var description: String {
        switch self {
        case .emptyFile: "the audio file contains no frames"
        case let .negativeFrameCount(frames): "the audio file reports \(frames) frames"
        case let .indeterminateDuration(reason): "the audio file's duration is not finite (\(reason))"
        case let .tooLong(seconds, maximum):
            "the audio file is \(String(format: "%.1f", seconds)) s long; the harness decodes at most \(Int(maximum)) s"
        case let .unrepresentableFrameCount(frames):
            "\(frames) frames do not fit AVAudioFrameCount and cannot be read in one buffer"
        case let .invalidChannelCount(channels): "the audio file reports \(channels) channels"
        case let .inputTooLarge(bytes, maximum):
            "the decoded input would need \(bytes) bytes of PCM; the harness allocates at most \(maximum)"
        }
    }
}

public enum AudioFileLimits {
    /// One hour of 16 kHz mono float is ~230 MB, and no standing harness mode
    /// reads more than a few minutes (long-form joins 1–3 minute clips, the
    /// throughput replay is 180 s). 30 minutes leaves headroom for a real
    /// dictation test while still bounding the allocation.
    public static let maximumDuration: TimeInterval = 30 * 60
    /// Hard cap on the input PCM buffer (`frames × channels × 4` bytes) before
    /// `AVAudioPCMBuffer` is asked to allocate it.
    public static let maximumInputBytes: Int64 = 512 * 1024 * 1024

    /// Validates a decoded file's frame count before any buffer is allocated.
    /// `AVAudioFrameCount(length)` traps for a negative or >`UInt32.max` value,
    /// so every caller must go through here first.
    public static func frameCapacity(length: AVAudioFramePosition, sampleRate: Double) throws -> AVAudioFrameCount {
        guard length > 0 else {
            throw length == 0 ? AudioFileLimit.emptyFile : AudioFileLimit.negativeFrameCount(length)
        }
        guard sampleRate.isFinite, sampleRate > 0 else {
            throw AudioFileLimit.indeterminateDuration("sample rate \(sampleRate)")
        }
        let seconds = Double(length) / sampleRate
        guard seconds.isFinite else {
            throw AudioFileLimit.indeterminateDuration("\(length) frames at \(sampleRate) Hz")
        }
        guard seconds <= maximumDuration else {
            throw AudioFileLimit.tooLong(seconds: seconds, maximum: maximumDuration)
        }
        guard length <= AVAudioFramePosition(AVAudioFrameCount.max) else {
            throw AudioFileLimit.unrepresentableFrameCount(length)
        }
        return AVAudioFrameCount(length)
    }

    /// Capacity for the converted 16 kHz buffer: the input frame count can be
    /// many times the output's, and it is the output that is handed on.
    public static func outputCapacity(seconds: Double, targetSampleRate: Double = sampleRate) throws
        -> AVAudioFrameCount {
        guard seconds.isFinite, seconds > 0 else {
            throw AudioFileLimit.indeterminateDuration("\(seconds) s")
        }
        guard seconds <= maximumDuration else {
            throw AudioFileLimit.tooLong(seconds: seconds, maximum: maximumDuration)
        }
        guard targetSampleRate.isFinite, targetSampleRate > 0 else {
            throw AudioFileLimit.indeterminateDuration("target sample rate \(targetSampleRate)")
        }
        let frames = (seconds * targetSampleRate).rounded(.up)
        guard frames.isFinite else {
            throw AudioFileLimit.indeterminateDuration("\(seconds) s at \(targetSampleRate) Hz")
        }
        guard frames <= Double(AVAudioFrameCount.max) else {
            throw AudioFileLimit.unrepresentableFrameCount(Int64(exactly: frames) ?? .max)
        }
        return AVAudioFrameCount(frames)
    }

    /// The input buffer's size, checked before it is allocated. Overflow and
    /// absurd files fail instead of trapping or exhausting memory.
    @discardableResult
    public static func inputByteCount(frames: AVAudioFrameCount, channels: AVAudioChannelCount) throws -> Int64 {
        guard channels > 0 else {
            throw AudioFileLimit.invalidChannelCount(channels)
        }
        let (bytes, overflow) = Int64(frames).multipliedReportingOverflow(by: Int64(channels) * 4)
        guard !overflow, bytes <= maximumInputBytes else {
            throw AudioFileLimit.inputTooLarge(bytes: overflow ? Int64.max : bytes, maximum: maximumInputBytes)
        }
        return bytes
    }
}

public func synthesize(text: String, voice: String, trailingSilenceSeconds: Double) throws -> [Float] {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("m44_\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: path) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    task.arguments = ["-v", voice, "-o", path.path, "--data-format=LEI16@16000", text]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw NSError(domain: "m44", code: 1, userInfo: [NSLocalizedDescriptionKey: "say failed for voice \(voice)"])
    }
    var samples = try loadSamples(from: path)
    if trailingSilenceSeconds > 0 {
        samples.append(contentsOf: [Float](repeating: 0, count: Int(trailingSilenceSeconds * sampleRate)))
    }
    return samples
}

public func loadSamples(from url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let inputFrames = try AudioFileLimits.frameCapacity(
        length: file.length, sampleRate: file.processingFormat.sampleRate
    )
    // Bound the input PCM allocation before `AVAudioPCMBuffer` asks for it.
    try AudioFileLimits.inputByteCount(frames: inputFrames, channels: file.processingFormat.channelCount)
    let seconds = Double(file.length) / file.processingFormat.sampleRate
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
    else { throw NSError(domain: "m44", code: 2) }
    let outputFrames = try AudioFileLimits.outputCapacity(seconds: seconds)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outputFrames) else {
        throw NSError(domain: "m44", code: 2)
    }
    if file.processingFormat.sampleRate == sampleRate, file.processingFormat.channelCount == 1 {
        try file.read(into: buffer)
    } else {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "m44", code: 3)
        }
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: inputFrames) else {
            throw NSError(domain: "m44", code: 2)
        }
        try file.read(into: inputBuffer)
        var error: NSError?
        // The converter may ask for input more than once; handing it the same
        // whole buffer again would duplicate the audio, so feed it exactly
        // once and report end of stream afterwards.
        var fedInput = false
        converter.convert(to: buffer, error: &error) { _, status in
            guard !fedInput else {
                status.pointee = .endOfStream
                return nil
            }
            fedInput = true
            status.pointee = .haveData
            return inputBuffer
        }
        if let error {
            throw error
        }
    }
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
}

/// CAF write for the Apple Speech (batch) file-based path — mirrors
/// AppleSpeechTranscriptionEngine.writeCAFFile exactly.
func writeCAFFile(samples: [Float], to url: URL) throws {
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
          let channel = buffer.floatChannelData?[0]
    else { throw NSError(domain: "m44", code: 4) }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
        guard let base = source.baseAddress else { return }
        channel.update(from: base, count: source.count)
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}
