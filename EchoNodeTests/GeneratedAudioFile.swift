import AVFoundation
import Foundation

/// Generates small WAV fixtures on disk, so decoder and coordinator tests need
/// no checked-in audio, models, or permissions.
enum GeneratedAudioFile {
    static func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a sine tone; every channel carries the same signal.
    @discardableResult
    static func writeTone(
        named name: String = "tone.wav", in directory: URL, sampleRate: Double = 16000, channels: AVAudioChannelCount = 1,
        seconds: Double, frequency: Double = 440, amplitude: Float = 0.5
    ) throws -> URL {
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let totalFrames = Int(sampleRate * seconds)
        let step = 8000
        var written = 0
        while written < totalFrames {
            let frames = min(step, totalFrames - written)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames)
            for channel in 0 ..< Int(channels) {
                let data = buffer.floatChannelData![channel]
                for index in 0 ..< frames {
                    let phase = 2 * Double.pi * frequency * Double(written + index) / sampleRate
                    data[index] = amplitude * Float(sin(phase))
                }
            }
            try file.write(from: buffer)
            written += frames
        }
        return url
    }
}
