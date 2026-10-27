import AVFoundation
@testable import EchoNode
import Foundation
import Synchronization
import Testing

/// Audio that belongs to a recording that has ended (or to a recovery attempt
/// that was abandoned) must never reach that recording's consumers after the
/// fact, or the next recording's crash-recovery spool.
@MainActor
struct AudioCaptureStaleAudioTests {
    private static let builtIn = AudioInputDevice.testBuiltIn
    private static let usb = AudioInputDevice.testUSB

    private func makeRig() throws -> CaptureRig {
        try CaptureRig(
            ranking: [
                RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name),
                RankedMicrophone(uid: Self.builtIn.uid, name: Self.builtIn.name)
            ],
            connected: [Self.usb, Self.builtIn]
        )
    }

    private func loseUSB(_ rig: CaptureRig) {
        rig.connected.removeAll { $0.uid == "usb" }
        rig.monitor.refresh()
    }

    private func loud(_ count: Int) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0 ..< count {
            buffer.floatChannelData?[0][index] = index.isMultiple(of: 2) ? 0.9 : -0.9
        }
        return buffer
    }

    // MARK: - An attempt that is still pending

    @Test func anAttemptThatIsStillStartingFeedsNeitherTheOldConsumerNorTheNextSpool() async throws {
        let rig = try makeRig()
        rig.recoveryBuildsBeforeWaiting = true
        let gate = AttemptGate()
        rig.recoveryGate = gate
        let streamed = Mutex<[Float]>([])
        try rig.service.start { chunk in streamed.withLock { $0 += chunk } }
        try #require(rig.sessions.first).hear(0.2, count: 1600)
        loseUSB(rig)
        while !gate.isWaiting {
            await Task.yield()
        }
        let late = try #require(rig.sessions.last)
        // A real start can deliver a tap buffer before it returns to its owner.
        try late.hear(0.9, count: 1600)

        let captured = rig.service.stop()
        let streamedAtStop = streamed.withLock { $0.count }
        try rig.service.start()
        try #require(rig.sessions.last).hear(0.4, count: 1600)
        // The recovery was invalidated by the stop but has not returned yet.
        try late.hear(0.9, count: 1600)
        let spool = try rig.readSpool()
        gate.release()
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        let second = rig.service.stop()

        #expect(captured.count == 1600)
        #expect(streamedAtStop == captured.count, "nothing the pending attempt heard reaches the old consumer")
        #expect(streamed.withLock { $0.count } == captured.count, "nor does anything after the attempt finally returns")
        #expect(spool.count == second.count, "the attempt must not append into the next recording's spool")
        #expect(!spool.contains { abs($0) > 0.8 })
        #expect(late.isStopped)
    }

    @Test func anAcceptedAttemptHandsOverWhatItHeardWhilePendingInOrder() async throws {
        let rig = try makeRig()
        rig.recoveryBuildsBeforeWaiting = true
        let gate = AttemptGate()
        rig.recoveryGate = gate
        let streamed = Mutex<[Float]>([])
        try rig.service.start { chunk in streamed.withLock { $0 += chunk } }
        try #require(rig.sessions.first).hear(0.2, count: 1600)
        loseUSB(rig)
        while !gate.isWaiting {
            await Task.yield()
        }
        let next = try #require(rig.sessions.last)
        try next.hear(0.4, count: 1600)
        #expect(streamed.withLock { $0.count } == 1600, "held back until the attempt is accepted")

        gate.release()
        await rig.settle()
        try next.hear(0.5, count: 1600)
        let spool = try rig.readSpool()
        let captured = rig.service.stop()

        #expect(captured.count == 4800)
        #expect(streamed.withLock { $0 } == captured, "the consumer saw every sample once, in order")
        #expect(spool == captured)
    }

    // MARK: - A callback already inside the consumer

    @Test func aCallbackAlreadyInsideTheConsumerCannotWriteIntoTheNextSpool() async throws {
        let rig = try makeRig()
        let entered = Mutex(false)
        let proceed = DispatchSemaphore(value: 0)
        try rig.service.start { chunk in
            if chunk.contains(where: { abs($0) > 0.8 }) {
                entered.withLock { $0 = true }
                proceed.wait()
            }
        }
        let first = try #require(rig.sessions.first)
        let processor = first.processor
        let buffer = loud(1600)
        nonisolated(unsafe) let delivered = buffer
        let delivery = Task.detached { _ = processor.process(delivered) }
        while !entered.withLock({ $0 }) {
            await Task.yield()
        }

        // The recording ends and another begins while that callback is still
        // running: stop() does not wait for it.
        let captured = rig.service.stop()
        try rig.service.start()
        try #require(rig.sessions.last).hear(0.4, count: 1600)
        proceed.signal()
        await delivery.value
        let spool = try rig.readSpool()
        let second = rig.service.stop()

        #expect(captured.count <= 1600)
        #expect(spool.count == second.count, "the late chunk was bound to the old recording's spool")
        #expect(!spool.contains { abs($0) > 0.8 })
    }
}
