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

    // MARK: - An attempt that stays pending for a long time

    private struct PendingResult {
        let streamed: [Float]
        let spool: [Float]
        let captured: [Float]
    }

    /// Runs a recovery whose attempt is pending for `seconds` of audio (a second
    /// per chunk, each second at its own level) and returns what the streaming
    /// consumer, the spool and the recording ended up with.
    private func pendingAttempt(
        seconds: Int, spoolCapacity: Int = 4 << 20, spoolDiskStalled: Bool = false
    ) async throws -> PendingResult {
        // A stalled disk makes the spool's cap trip deterministically.
        let diskGate = spoolDiskStalled ? DispatchSemaphore(value: 0) : nil
        let rig = try CaptureRig(
            ranking: [
                RankedMicrophone(uid: Self.usb.uid, name: Self.usb.name),
                RankedMicrophone(uid: Self.builtIn.uid, name: Self.builtIn.name)
            ],
            connected: [Self.usb, Self.builtIn], spoolCapacity: spoolCapacity,
            spoolWritesWaitFor: diskGate
        )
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
        for second in 0 ..< seconds {
            try late.hear(0.1 + 0.01 * Float(second), count: 16000)
        }
        #expect(streamed.withLock { $0.count } == 1600, "nothing of the pending attempt is passed on before it is accepted")

        gate.release()
        await rig.settle()
        try late.hear(0.5, count: 1600)
        diskGate?.signal()
        let spool = try rig.readSpool()
        let captured = rig.service.stop()
        return PendingResult(streamed: streamed.withLock { $0 }, spool: spool, captured: captured)
    }

    @Test func aSixSecondPendingAttemptReachesStreamingCompleteAndInOrder() async throws {
        let result = try await pendingAttempt(seconds: 6)

        let expectedCount = 1600 + 6 * 16000 + 1600
        #expect(result.captured.count == expectedCount)
        #expect(result.streamed == result.captured, "the final transcript is built from this stream")
        #expect(result.spool == result.captured)
    }

    @Test func aSeventySecondPendingAttemptNeverLeavesAGapInTheMiddleOfTheSpool() async throws {
        let result = try await pendingAttempt(seconds: 70)

        let expectedCount = 1600 + 70 * 16000 + 1600
        #expect(result.captured.count == expectedCount)
        #expect(result.streamed == result.captured)
        // Whatever the spool kept is a continuous prefix of the recording.
        #expect(!result.spool.isEmpty)
        #expect(result.spool == Array(result.captured.prefix(result.spool.count)))
    }

    @Test func whenTheReplayWouldExceedTheSpoolCapTheSpoolKeepsAContinuousPrefix() async throws {
        let result = try await pendingAttempt(seconds: 30, spoolCapacity: 256 << 10, spoolDiskStalled: true)

        #expect(result.streamed == result.captured, "the cap only limits the backup, never live transcription")
        #expect(!result.spool.isEmpty)
        #expect(result.spool.count < result.captured.count)
        #expect(result.spool == Array(result.captured.prefix(result.spool.count)))
    }

    @Test func anAttemptAcceptedWhileItsTapKeepsDeliveringHasNoGapOrRepeatAtTheSeam() async throws {
        for _ in 0 ..< 10 {
            let rig = try makeRig()
            rig.recoveryBuildsBeforeWaiting = true
            let gate = AttemptGate()
            rig.recoveryGate = gate
            let streamed = Mutex<[Float]>([])
            try rig.service.start { chunk in streamed.withLock { $0 += chunk } }
            loseUSB(rig)
            while !gate.isWaiting {
                await Task.yield()
            }
            let processor = try #require(rig.sessions.last).processor
            let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
            let fed = Mutex(0)
            let chunks = 300
            nonisolated(unsafe) let unsafeProcessor = processor
            nonisolated(unsafe) let unsafeFormat = format
            // The tap thread feeds ever-increasing values while the attempt is accepted.
            let producer = Task.detached {
                for index in 0 ..< chunks {
                    let buffer = AVAudioPCMBuffer(pcmFormat: unsafeFormat, frameCapacity: 160)!
                    buffer.frameLength = 160
                    for frame in 0 ..< 160 {
                        buffer.floatChannelData?[0][frame] = Float(index * 160 + frame) / 100_000
                    }
                    _ = unsafeProcessor.process(buffer)
                    fed.withLock { $0 += 1 }
                }
            }
            while fed.withLock({ $0 }) < 20 {
                await Task.yield()
            }
            gate.release()
            await producer.value
            await rig.settle()
            let captured = rig.service.stop()

            #expect(captured.count == chunks * 160)
            #expect(streamed.withLock { $0 } == captured, "every sample once, in order, across the seam")
        }
    }
}
