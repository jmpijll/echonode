import AVFoundation
@testable import EchoNode
import Foundation
import Synchronization
import Testing

/// Drives the tap processor with generated buffers, the way the engine's
/// tap callback would, with no microphone or permission involved.
struct AudioTapProcessorTests {
    private func tapBuffer(format: AVAudioFormat, frames: Int, startFrame: Int) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0 ..< Int(format.channelCount) {
            let data = try #require(buffer.floatChannelData)[channel]
            for index in 0 ..< frames {
                data[index] = 0.5 * Float(sin(2 * Double.pi * 440 * Double(startFrame + index) / format.sampleRate))
            }
        }
        return buffer
    }

    @Test func buffersOfChangingSizesAreConvertedAndAccumulatedInOrder() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        let delivered = Mutex<[Float]>([])
        let processor = try #require(AudioTapProcessor(inputFormat: format) { chunk in
            delivered.withLock { $0.append(contentsOf: chunk) }
        })

        // A smaller buffer first, then larger ones that force the reused
        // conversion buffer to be replaced, then a small one again.
        var start = 0
        for frames in [480, 4800, 480, 9600, 4096] {
            let level = try processor.process(tapBuffer(format: format, frames: frames, startFrame: start))
            #expect(level > 0.1)
            start += frames
        }

        let accumulated = processor.drain()
        let expected = Double(start) / 3
        #expect(abs(Double(accumulated.count) - expected) < 64)
        #expect(delivered.withLock { $0 } == accumulated, "the live consumer sees exactly what the accumulator keeps")
        #expect(accumulated.map(abs).max() ?? 0 > 0.4)
        #expect(accumulated.map(abs).max() ?? 2 <= 0.6)
    }

    @Test func drainResetsTheAccumulator() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let processor = try #require(AudioTapProcessor(inputFormat: format))
        _ = try processor.process(tapBuffer(format: format, frames: 1600, startFrame: 0))

        #expect(processor.drain().count == 1600)
        #expect(processor.drain().isEmpty)
    }

    @Test(arguments: [44100.0, 48000.0])
    func finishDeliversTheResamplersLastSamplesToEveryConsumer(sampleRate: Double) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
        let delivered = Mutex<[Float]>([])
        let processor = try #require(AudioTapProcessor(inputFormat: format) { chunk in
            delivered.withLock { $0.append(contentsOf: chunk) }
        })
        var start = 0
        for _ in 0 ..< 10 {
            _ = try processor.process(tapBuffer(format: format, frames: 4096, startFrame: start))
            start += 4096
        }
        let before = delivered.withLock { $0.count }

        processor.finish()

        let after = delivered.withLock { $0.count }
        #expect(after > before, "the converter was still holding samples")
        // Everything that went in comes out: the 16 kHz count of the input, give or take rounding.
        #expect(abs(Double(after) - Double(start) * 16000 / sampleRate) < 2)
        #expect(processor.drain().count == after)
    }

    @Test func finishBeforeAnythingWasProcessedAddsNothing() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        let processor = try #require(AudioTapProcessor(inputFormat: format))
        processor.finish()
        #expect(processor.drain().isEmpty)
    }
}
