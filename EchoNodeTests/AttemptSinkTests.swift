@testable import EchoNode
import Foundation
import Synchronization
import Testing

struct AttemptSinkTests {
    /// What a door handed on, in order, as the separate calls it made.
    private final nonisolated class Received: Sendable {
        private let calls = Mutex<[[Float]]>([])

        var sink: @Sendable ([Float]) -> Void {
            { [self] chunk in calls.withLock { $0.append(chunk) } }
        }

        var chunks: [[Float]] {
            calls.withLock { $0 }
        }

        var samples: [Float] {
            chunks.flatMap(\.self)
        }
    }

    /// A stand-in for a session's accumulator and its tap: a chunk is appended
    /// to the accumulator first and then delivered to the door, as
    /// `AudioTapProcessor` does.
    private final nonisolated class FakeTap: Sendable {
        private let accumulator = Mutex<[Float]>([])
        let door: AttemptSink

        init(door: AttemptSink) {
            self.door = door
        }

        func hear(_ chunk: [Float]) {
            accumulator.withLock { $0 += chunk }
            door.sink(chunk)
        }

        /// A chunk that is already accumulated but has not reached the door yet.
        func accumulateOnly(_ chunk: [Float]) {
            accumulator.withLock { $0 += chunk }
        }

        func accumulated(in range: Range<Int>) -> [Float] {
            accumulator.withLock { Array($0[range]) }
        }

        func adopt() {
            door.adopt { accumulated(in: $0) }
        }
    }

    private func ramp(_ range: Range<Int>) -> [Float] {
        range.map(Float.init)
    }

    @Test func aLiveDoorPassesChunksStraightThrough() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .live)
        door.sink([1, 2])
        door.sink([3])
        #expect(received.chunks == [[1, 2], [3]])
    }

    @Test func aStagingDoorPassesNothingOnUntilItIsAdopted() {
        let received = Received()
        let tap = FakeTap(door: AttemptSink(target: received.sink, phase: .staging))
        tap.hear(ramp(0 ..< 30))
        tap.hear(ramp(30 ..< 60))
        #expect(received.samples.isEmpty)

        tap.adopt()
        #expect(received.samples == ramp(0 ..< 60))

        tap.hear([60])
        #expect(received.samples == ramp(0 ..< 61), "live after the replay, with no repeat")
    }

    @Test func aLongPendingAttemptIsReplayedWholeInOrderInBoundedSlices() {
        let received = Received()
        let tap = FakeTap(door: AttemptSink(target: received.sink, phase: .staging))
        let total = 70 * 16000
        var next = 0
        while next < total {
            let size = min(1600, total - next)
            tap.hear(ramp(next ..< next + size))
            next += size
        }

        tap.adopt()

        let expected = ramp(0 ..< total)
        #expect(received.samples == expected, "nothing lost from the middle, however long the wait")
        #expect(received.chunks.allSatisfy { $0.count <= AttemptSink.handOverChunk })
        #expect(received.chunks.count == 70)
    }

    @Test func aChunkThatArrivesDuringTheReplayIsReplayedOnceAtTheEnd() {
        let received = Received()
        let injected = Mutex(false)
        // The sink needs the tap, and the tap needs the sink: the box breaks
        // the cycle without an unsafe cross-thread variable.
        let tapBox = Mutex<FakeTap?>(nil)
        let sink: @Sendable ([Float]) -> Void = { chunk in
            received.sink(chunk)
            let isFirst = injected.withLock { alreadyInjected -> Bool in
                let first = !alreadyInjected
                alreadyInjected = true
                return first
            }
            if isFirst, let tap = tapBox.withLock({ $0 }) {
                tap.hear([999])
            }
        }
        let tap = FakeTap(door: AttemptSink(target: sink, phase: .staging))
        tapBox.withLock { $0 = tap }
        tap.hear(ramp(0 ..< 10))

        tap.adopt()
        tap.hear([1000])

        let expected: [Float] = ramp(0 ..< 10) + [999, 1000]
        #expect(received.samples == expected)
    }

    @Test func aChunkAccumulatedButNotYetDeliveredAtAdoptionArrivesLiveExactlyOnce() {
        let received = Received()
        let tap = FakeTap(door: AttemptSink(target: received.sink, phase: .staging))
        tap.hear(ramp(0 ..< 10))
        // The tap thread has appended 10..<20 but not handed it to the door.
        tap.accumulateOnly(ramp(10 ..< 20))

        tap.adopt()
        #expect(received.samples == ramp(0 ..< 10), "only what the door has seen is replayed")

        tap.door.sink(ramp(10 ..< 20))
        #expect(received.samples == ramp(0 ..< 20))
    }

    @Test func adoptingWhileTheTapKeepsDeliveringNeitherLosesNorRepeatsASample() async {
        for _ in 0 ..< 50 {
            let received = Received()
            let tap = FakeTap(door: AttemptSink(target: received.sink, phase: .staging))
            let delivered = Mutex(0)
            let chunks = 2000
            let producer = Task.detached {
                for index in 0 ..< chunks {
                    tap.hear([Float(index * 2), Float(index * 2 + 1)])
                    delivered.withLock { $0 += 1 }
                }
            }
            // Adopt while the tap thread is part-way through.
            while delivered.withLock({ $0 }) < 20 {
                await Task.yield()
            }
            tap.adopt()
            await producer.value

            #expect(tap.door.isLiveForTesting)
            let expected = ramp(0 ..< chunks * 2)
            #expect(received.samples == expected)
        }
    }

    @Test func aClosedDoorDropsEverythingAndAdoptsNothing() {
        let received = Received()
        let tap = FakeTap(door: AttemptSink(target: received.sink, phase: .staging))
        tap.hear([1, 2, 3])
        tap.door.close()
        tap.hear([4])

        tap.adopt()
        tap.hear([5])

        #expect(received.samples.isEmpty)
    }
}
