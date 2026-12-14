@testable import EchoNode
import Foundation
import Synchronization
import Testing

/// The recovery writer's off-tap behavior: ordering, bounded queueing,
/// drain-on-stop and restart isolation, driven through a controllable sink
/// instead of the real spool file.
struct RecordingRecoveryWriterTests {
    private final nonisolated class EventLog: Sendable {
        private let events = Mutex<[String]>([])

        func record(_ event: String) {
            events.withLock { $0.append(event) }
        }

        var all: [String] {
            events.withLock { $0 }
        }
    }

    /// Records every call, optionally pausing each write (`delay`) or holding
    /// it until `release()` (`gated`), and can be told to fail from a given
    /// write onward.
    private final nonisolated class FakeSink: RecoverySink, @unchecked Sendable {
        struct Failure: Error {}

        let name: String
        private let log: EventLog
        private let delay: Duration?
        private let gate: DispatchSemaphore?
        private let failFromWrite: Int?
        private struct State {
            var written: [Float] = []
            var closed = false
            var attempts = 0
        }

        private let state = Mutex(State())

        init(name: String, log: EventLog, delay: Duration? = nil, gated: Bool = false, failFromWrite: Int? = nil) {
            self.name = name
            self.log = log
            self.delay = delay
            gate = gated ? DispatchSemaphore(value: 0) : nil
            self.failFromWrite = failFromWrite
            log.record("open \(name)")
        }

        func release(times: Int = 1000) {
            for _ in 0 ..< times {
                gate?.signal()
            }
        }

        func write(_ samples: [Float]) throws {
            gate?.wait()
            if let delay {
                Thread.sleep(forTimeInterval: Double(delay.components.attoseconds) / 1e18)
            }
            let attempt = state.withLock { state -> Int in
                state.attempts += 1
                return state.attempts
            }
            if let failFromWrite, attempt >= failFromWrite {
                throw Failure()
            }
            state.withLock { $0.written.append(contentsOf: samples) }
            log.record("write \(name) \(samples.count)")
        }

        func close() {
            state.withLock { $0.closed = true }
            log.record("close \(name)")
        }

        var written: [Float] {
            state.withLock { $0.written }
        }

        var isClosed: Bool {
            state.withLock { $0.closed }
        }

        var attempts: Int {
            state.withLock { $0.attempts }
        }
    }

    private final nonisolated class SinkBox: Sendable {
        let log = EventLog()
        private let sinks = Mutex<[FakeSink]>([])

        func add(_ sink: FakeSink) {
            sinks.withLock { $0.append(sink) }
        }

        subscript(index: Int) -> FakeSink {
            sinks.withLock { $0[index] }
        }

        var count: Int {
            sinks.withLock { $0.count }
        }
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeRecovery(
        directory: URL, maxPendingBytes: Int = 4 << 20, sinks: SinkBox = SinkBox(),
        make: @escaping @Sendable (String, EventLog) -> FakeSink = { FakeSink(name: $0, log: $1) }
    ) -> (recovery: RecordingRecovery, sinks: SinkBox) {
        let recovery = RecordingRecovery(baseDirectory: directory, maxPendingBytes: maxPendingBytes) { _ in
            let sink = make(String(UnicodeScalar(UInt8(65 + sinks.count))), sinks.log)
            sinks.add(sink)
            return sink
        }
        return (recovery, sinks)
    }

    private func chunk(_ value: Float, count: Int = 100) -> [Float] {
        Array(repeating: value, count: count)
    }

    /// A stop followed by a bounded wait for its queued cleanup to finish.
    private func settle(_ recovery: RecordingRecovery) {
        recovery.endSpool()
        #expect(recovery.waitUntilIdle(timeout: 5))
    }

    private func spoolExists(_ directory: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.contains(where: RecordingRecovery.isActiveSpoolFileName)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test func slowWriterReceivesEveryChunkInOrderAndStopDrainsThemBeforeClosing() throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, delay: .milliseconds(15)) }

        let spool = recovery.beginSpool()
        for value in 1 ... 6 {
            recovery.append(chunk(Float(value), count: value), to: spool)
        }
        settle(recovery)

        let expected = (1 ... 6).flatMap { chunk(Float($0), count: $0) }
        #expect(sinks[0].written == expected)
        #expect(sinks[0].isClosed)
        #expect(sinks.log.all == ["open A"] + (1 ... 6).map { "write A \($0)" } + ["close A"])
        #expect(!spoolExists(directory))
    }

    @Test func appendNeverWaitsOnASlowSink() async throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, gated: true) }
        let spool = recovery.beginSpool()
        await waitUntil { sinks.count == 1 }

        for value in 1 ... 3 {
            recovery.append(chunk(Float(value)), to: spool)
        }

        #expect(sinks[0].written.isEmpty, "the writer is still stuck, yet every append already returned")
        sinks[0].release()
        settle(recovery)
        #expect(sinks[0].written.count == 300)
    }

    @Test func queueOverflowStopsTheBackupWithoutDroppingWhatWasQueuedOrBlockingAppend() async throws {
        let directory = try makeDirectory()
        let chunkBytes = 100 * MemoryLayout<Float>.size
        let (recovery, sinks) = makeRecovery(directory: directory, maxPendingBytes: 2 * chunkBytes) {
            FakeSink(name: $0, log: $1, gated: true)
        }
        let spool = recovery.beginSpool()
        await waitUntil { sinks.count == 1 }

        for value in 1 ... 5 {
            recovery.append(chunk(Float(value)), to: spool)
        }
        sinks[0].release()
        await waitUntil { sinks[0].written.count == 200 }
        recovery.append(chunk(6), to: spool)
        settle(recovery)

        #expect(sinks[0].written == chunk(1) + chunk(2), "chunks past the bound are dropped, and none after the first drop")
    }

    @Test func theByteCapHoldsAcrossStopStartCyclesWhileTheDiskIsStalledAndRecoversAfterDraining() async throws {
        let directory = try makeDirectory()
        let chunkBytes = 100 * MemoryLayout<Float>.size
        let (recovery, sinks) = makeRecovery(directory: directory, maxPendingBytes: 2 * chunkBytes) {
            FakeSink(name: $0, log: $1, gated: $0 == "A")
        }

        let first = recovery.beginSpool()
        recovery.append(chunk(1), to: first)
        await waitUntil { sinks.count == 1 }
        recovery.endSpool()
        let second = recovery.beginSpool()
        recovery.append(chunk(2), to: second)
        recovery.endSpool()
        let third = recovery.beginSpool()
        recovery.append(chunk(3), to: third)
        recovery.endSpool()
        sinks[0].release()
        #expect(recovery.waitUntilIdle(timeout: 5))

        #expect(sinks.count == 3)
        #expect(sinks[0].written == chunk(1))
        #expect(sinks[1].written == chunk(2))
        #expect(sinks[2].written.isEmpty, "a third session's chunk exceeds the shared cap while the first write is stuck")

        let fourth = recovery.beginSpool()
        recovery.append(chunk(4), to: fourth)
        recovery.endSpool()
        #expect(recovery.waitUntilIdle(timeout: 5))
        #expect(sinks[3].written == chunk(4), "capacity returns once the queue has drained")
    }

    @Test func aRestartedRecordingNeverSeesTheEarlierOnesChunksOrFile() throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, delay: .milliseconds(10)) }

        let first = recovery.beginSpool()
        recovery.append(chunk(1), to: first)
        recovery.append(chunk(2), to: first)
        recovery.endSpool()
        let second = recovery.beginSpool()
        recovery.append(chunk(3), to: second)
        settle(recovery)

        #expect(sinks[0].written == chunk(1) + chunk(2))
        #expect(sinks[1].written == chunk(3))
        #expect(try #require(sinks.log.all.firstIndex(of: "close A")) < sinks.log.all.firstIndex(of: "open B")!)
        #expect(!spoolExists(directory))
    }

    @Test func aRecordingStartedRightAfterAStopKeepsItsOwnFile() async throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory)

        recovery.beginSpool()
        recovery.endSpool()
        let second = recovery.beginSpool()
        recovery.append(chunk(1), to: second)
        await waitUntil { sinks.count == 2 && sinks[1].written.count == 100 }

        #expect(spoolExists(directory), "the earlier recording's cleanup must not delete the new one's file")
        settle(recovery)
        #expect(!spoolExists(directory))
    }

    @Test func stopReturnsWhileTheSinkIsStalledAndCleansUpOnceItRecovers() async throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, gated: true) }
        let spool = recovery.beginSpool()
        recovery.append(chunk(1), to: spool)
        await waitUntil { sinks.count == 1 }

        recovery.endSpool()

        #expect(!sinks[0].isClosed, "stop returned although the write is still blocked")
        #expect(spoolExists(directory))
        #expect(!recovery.waitUntilIdle(timeout: 0.05), "termination's bounded wait gives up instead of hanging")
        sinks[0].release()
        #expect(recovery.waitUntilIdle(timeout: 5))
        #expect(sinks[0].written == chunk(1))
        #expect(sinks[0].isClosed)
        #expect(!spoolExists(directory))
    }

    @Test func aFastStopStartStopKeepsEachRecordingsWritesAndFileApart() throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, delay: .milliseconds(5)) }

        for round in 1 ... 3 {
            let spool = recovery.beginSpool()
            recovery.append(chunk(Float(round)), to: spool)
            recovery.append(chunk(Float(round) + 0.5), to: spool)
            recovery.endSpool()
        }
        #expect(recovery.waitUntilIdle(timeout: 5))

        #expect(sinks.log.all == [
            "open A", "write A 100", "write A 100", "close A",
            "open B", "write B 100", "write B 100", "close B",
            "open C", "write C 100", "write C 100", "close C"
        ])
        #expect(sinks[2].written == chunk(3) + chunk(3.5))
        #expect(!spoolExists(directory))
    }

    @Test func chunksArrivingAfterStopAreIgnored() throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory)
        let spool = recovery.beginSpool()
        recovery.append(chunk(1), to: spool)
        settle(recovery)

        recovery.append(chunk(2), to: spool)
        settle(recovery)

        #expect(sinks[0].written == chunk(1))
        #expect(!spoolExists(directory))
    }

    @Test func aFailingWriteStopsFurtherWritesButCaptureCleanupStillWorks() throws {
        let directory = try makeDirectory()
        let (recovery, sinks) = makeRecovery(directory: directory) { FakeSink(name: $0, log: $1, failFromWrite: 2) }

        let spool = recovery.beginSpool()
        for value in 1 ... 4 {
            recovery.append(chunk(Float(value)), to: spool)
        }
        settle(recovery)

        #expect(sinks[0].written == chunk(1))
        #expect(sinks[0].attempts == 2, "no write is attempted after the first failure")
        #expect(sinks[0].isClosed)
        #expect(!spoolExists(directory))
    }

    @Test func aSpoolThatCouldNotBeOpenedStillCleansUpAndAcceptsAppends() throws {
        let directory = try makeDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory) { _ in nil }

        let spool = recovery.beginSpool()
        recovery.append(chunk(1), to: spool)
        settle(recovery)

        #expect(!spoolExists(directory))
    }

    @Test func claimWaitsForQueuedChunksBeforeReadingTheSpool() throws {
        let directory = try makeDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let samples = Array(repeating: Float(0.25), count: SpeechTrimming.minimumTranscribableSamples + 10)

        let spool = recovery.beginSpool()
        for piece in stride(from: 0, to: samples.count, by: 1000) {
            recovery.append(Array(samples[piece ..< min(piece + 1000, samples.count)]), to: spool)
        }

        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == samples)
        #expect(claimed.acknowledge())
    }
}
