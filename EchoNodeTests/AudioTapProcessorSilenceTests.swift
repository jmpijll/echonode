import AVFoundation
@testable import EchoNode
import Foundation
import Testing

/// The silence scan reads whatever layout and sample type the device hands
/// over, so these feed it buffers shaped like each.
struct AudioTapProcessorSilenceTests {
    private static let frames = 4800
    private static let rate = 48000.0

    private func format(_ common: AVAudioCommonFormat, channels: AVAudioChannelCount, interleaved: Bool) throws -> AVAudioFormat {
        try #require(AVAudioFormat(commonFormat: common, sampleRate: Self.rate, channels: channels, interleaved: interleaved))
    }

    private func buffer(_ format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.frames)))
        buffer.frameLength = AVAudioFrameCount(Self.frames)
        return buffer
    }

    /// A second of the same buffer, enough to pass the grace period.
    private func isSilent(_ buffer: AVAudioPCMBuffer) throws -> Bool {
        let processor = try #require(AudioTapProcessor(inputFormat: buffer.format))
        for _ in 0 ..< 12 {
            _ = processor.process(buffer)
        }
        return processor.inputIsSilent
    }

    // MARK: - Per-channel span

    @Test func differentConstantOffsetsPerChannelAreStillSilence() throws {
        let stereo = try buffer(format(.pcmFormatFloat32, channels: 2, interleaved: false))
        let data = try #require(stereo.floatChannelData)
        data[0].update(repeating: 0.02, count: Self.frames)
        data[1].update(repeating: -0.02, count: Self.frames)
        #expect(try isSilent(stereo))
    }

    @Test func differentConstantOffsetsPerChannelInAnInterleavedBufferAreSilence() throws {
        let stereo = try buffer(format(.pcmFormatFloat32, channels: 2, interleaved: true))
        let data = try #require(stereo.floatChannelData)[0]
        for frame in 0 ..< Self.frames {
            data[frame * 2] = 0.02
            data[frame * 2 + 1] = -0.02
        }
        #expect(try isSilent(stereo))
    }

    // MARK: - Interleaved layout

    @Test func aSignalLateInAnInterleavedBufferIsHeard() throws {
        let stereo = try buffer(format(.pcmFormatFloat32, channels: 2, interleaved: true))
        let data = try #require(stereo.floatChannelData)[0]
        data.update(repeating: 0, count: Self.frames * 2)
        for frame in 3000 ..< Self.frames {
            data[frame * 2] = frame.isMultiple(of: 2) ? 0.1 : -0.1
        }
        #expect(try !isSilent(stereo))
    }

    @Test func aSignalOnTheSecondInterleavedChannelIsHeard() throws {
        let stereo = try buffer(format(.pcmFormatFloat32, channels: 2, interleaved: true))
        let data = try #require(stereo.floatChannelData)[0]
        data.update(repeating: 0, count: Self.frames * 2)
        for frame in 0 ..< Self.frames {
            data[frame * 2 + 1] = frame.isMultiple(of: 2) ? 0.1 : -0.1
        }
        #expect(try !isSilent(stereo))
    }

    // MARK: - Integer formats

    @Test func anAllZeroInt16BufferIsSilence() throws {
        let zeros = try buffer(format(.pcmFormatInt16, channels: 1, interleaved: false))
        try #require(zeros.int16ChannelData).pointee.update(repeating: 0, count: Self.frames)
        #expect(try isSilent(zeros))
    }

    @Test func anInt16SignalIsHeard() throws {
        let speech = try buffer(format(.pcmFormatInt16, channels: 1, interleaved: false))
        let data = try #require(speech.int16ChannelData).pointee
        for frame in 0 ..< Self.frames {
            data[frame] = frame.isMultiple(of: 2) ? 300 : -300
        }
        #expect(try !isSilent(speech))
    }

    @Test func oneLSBOfInt16DitherIsSilence() throws {
        let dither = try buffer(format(.pcmFormatInt16, channels: 1, interleaved: false))
        let data = try #require(dither.int16ChannelData).pointee
        for frame in 0 ..< Self.frames {
            data[frame] = frame.isMultiple(of: 2) ? 1 : -1
        }
        #expect(try isSilent(dither))
    }

    @Test func anAllZeroInt32BufferIsSilence() throws {
        let zeros = try buffer(format(.pcmFormatInt32, channels: 1, interleaved: false))
        try #require(zeros.int32ChannelData).pointee.update(repeating: 0, count: Self.frames)
        #expect(try isSilent(zeros))
    }

    @Test func anInt32SignalIsHeard() throws {
        let speech = try buffer(format(.pcmFormatInt32, channels: 2, interleaved: true))
        let data = try #require(speech.int32ChannelData)[0]
        data.update(repeating: 0, count: Self.frames * 2)
        for frame in 0 ..< Self.frames {
            data[frame * 2 + 1] = frame.isMultiple(of: 2) ? 20_000_000 : -20_000_000
        }
        #expect(try !isSilent(speech))
    }

    @Test func aQuietInt16SignalAboveTheThresholdIsHeard() throws {
        // Ten LSBs peak to peak is 3e-4 of full scale, over the threshold.
        let faint = try buffer(format(.pcmFormatInt16, channels: 1, interleaved: false))
        let data = try #require(faint.int16ChannelData).pointee
        for frame in 0 ..< Self.frames {
            data[frame] = frame.isMultiple(of: 2) ? 5 : -5
        }
        #expect(try !isSilent(faint))
    }

    // MARK: - 64-bit float

    @Test func anAllZeroFloat64BufferIsSilence() throws {
        let zeros = try buffer(format(.pcmFormatFloat64, channels: 1, interleaved: false))
        let data = try #require(zeros.mutableAudioBufferList.pointee.mBuffers.mData).assumingMemoryBound(to: Double.self)
        data.update(repeating: 0, count: Self.frames)
        #expect(try isSilent(zeros))
    }

    @Test func aFloat64SignalLateOnTheSecondInterleavedChannelIsHeard() throws {
        let stereo = try buffer(format(.pcmFormatFloat64, channels: 2, interleaved: true))
        let data = try #require(stereo.mutableAudioBufferList.pointee.mBuffers.mData).assumingMemoryBound(to: Double.self)
        data.update(repeating: 0, count: Self.frames * 2)
        for frame in 3000 ..< Self.frames {
            data[frame * 2 + 1] = frame.isMultiple(of: 2) ? 0.1 : -0.1
        }
        #expect(try !isSilent(stereo))
    }

    @Test func differentConstantOffsetsPerFloat64ChannelAreSilence() throws {
        let stereo = try buffer(format(.pcmFormatFloat64, channels: 2, interleaved: false))
        let list = UnsafeMutableAudioBufferListPointer(stereo.mutableAudioBufferList)
        for (channel, value) in [0.02, -0.02].enumerated() {
            let data = try #require(list[channel].mData).assumingMemoryBound(to: Double.self)
            data.update(repeating: value, count: Self.frames)
        }
        #expect(try isSilent(stereo))
    }
}
