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

    private func ramp(_ range: Range<Int>) -> [Float] {
        range.map(Float.init)
    }

    @Test func aLiveDoorPassesChunksStraightThrough() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .live)
        door.sink([1, 2])
        door.sink([3])
        #expect(received.chunks == [[1, 2], [3]])
        #expect(door.stagingStorage == nil, "a live door never stages, so it holds no ring")
    }

    @Test func aStagingDoorHoldsEverythingUntilItIsAdopted() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .staging, stagingCapacity: 100)
        door.sink(ramp(0 ..< 30))
        door.sink(ramp(30 ..< 60))
        #expect(received.samples.isEmpty)

        #expect(door.adopt() == 0)
        #expect(received.samples == ramp(0 ..< 60))

        door.sink([60])
        #expect(received.samples == ramp(0 ..< 61), "live after the hand-over")
    }

    @Test func stagingKeepsTheMostRecentSamplesInOrderAndCountsTheDrops() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .staging, stagingCapacity: 100)
        // Awkward sizes so the ring wraps in different places.
        var next = 0
        for size in [30, 45, 7, 60, 13, 29, 1, 80] {
            door.sink(ramp(next ..< next + size))
            next += size
        }
        #expect(door.stagedCount == 100)

        #expect(door.adopt() == next - 100)
        #expect(received.samples == ramp(next - 100 ..< next))
    }

    @Test func aChunkLargerThanTheRingKeepsItsNewestSamples() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .staging, stagingCapacity: 100)
        door.sink(ramp(0 ..< 10))
        door.sink(ramp(10 ..< 350))

        #expect(door.adopt() == 250)
        #expect(received.samples == ramp(250 ..< 350))
    }

    @Test func theRingIsAllocatedOnceAndNeverGrowsOrMoves() {
        let door = AttemptSink(target: { _ in }, phase: .staging, stagingCapacity: 100)
        let storage = door.stagingStorage
        #expect(storage != nil)
        for round in 0 ..< 50 {
            door.sink(ramp(round ..< round + 37))
            #expect(door.stagedCount <= 100, "staging is bounded")
            #expect(door.stagingStorage == storage, "delivering never reallocates the ring")
        }
    }

    @Test func theHandOverComesInSlicesThatRespectTheSpoolCapacity() {
        let received = Received()
        let capacity = AttemptSink.defaultStagingCapacity
        let door = AttemptSink(target: received.sink, phase: .staging)
        door.sink(ramp(0 ..< capacity))

        door.adopt()

        #expect(received.chunks.count == capacity / AttemptSink.handOverChunk)
        #expect(received.chunks.allSatisfy { $0.count <= AttemptSink.handOverChunk })
        #expect(received.samples == ramp(0 ..< capacity))
        // Bytes offered to the spool at once stay a small slice of its cap.
        let spoolCap = 4 << 20
        #expect(AttemptSink.handOverChunk * MemoryLayout<Float>.size * 8 < spoolCap)
        #expect(capacity * MemoryLayout<Float>.size < spoolCap)
    }

    @Test func chunksThatArriveDuringTheHandOverJoinTheEndOfIt() {
        let received = Received()
        nonisolated(unsafe) var door: AttemptSink?
        let injected = Mutex(false)
        let sink: @Sendable ([Float]) -> Void = { chunk in
            received.sink(chunk)
            if injected.withLock({ let first = !$0
                $0 = true
                return first }) {
                door?.sink([999])
            }
        }
        door = AttemptSink(target: sink, phase: .staging, stagingCapacity: 100)
        door?.sink(ramp(0 ..< 10))

        door?.adopt()

        #expect(received.samples == ramp(0 ..< 10) + [999])
    }

    @Test func aClosedDoorDropsEverythingAndAdoptsNothing() {
        let received = Received()
        let door = AttemptSink(target: received.sink, phase: .staging, stagingCapacity: 100)
        door.sink([1, 2, 3])
        door.close()
        door.sink([4])

        door.adopt()
        door.sink([5])

        #expect(received.samples.isEmpty)
    }
}
