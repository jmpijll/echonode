@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// `InsightsStore`: stats computed off the main actor, reused until history
/// changes or a coach window boundary passes, refreshed on their own while the
/// Library stays open, and never overwritten by a request that was overtaken.
/// Counting closures and a fake clock/sleeper prove each of those directly.
@MainActor
struct InsightsStoreTests {
    private let day: TimeInterval = 24 * 60 * 60
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func key(_ count: Int) -> HistoryKey {
        HistoryKey(count: count, newestTimestamp: base)
    }

    // MARK: - Test doubles

    /// Holds computations for chosen keys until the test lets them through.
    private actor Gate {
        private var held: Set<HistoryKey> = []
        private var waiters: [HistoryKey: [CheckedContinuation<Void, Never>]] = [:]

        func hold(_ key: HistoryKey) {
            held.insert(key)
        }

        func wait(_ key: HistoryKey) async {
            guard held.contains(key) else { return }
            await withCheckedContinuation { waiters[key, default: []].append($0) }
        }

        func release(_ key: HistoryKey) {
            held.remove(key)
            waiters.removeValue(forKey: key)?.forEach { $0.resume() }
        }
    }

    /// A sleeper the test fires by hand; records every delay it was asked for.
    private final nonisolated class Sleeper: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: [(id: Int, continuation: CheckedContinuation<Void, Error>)] = []
        private var nextID = 0
        private var requested: [TimeInterval] = []

        var requestedDelays: [TimeInterval] {
            lock.withLock { requested }
        }

        /// Sleeps currently waiting to be fired (cancelled ones are gone).
        var pendingCount: Int {
            lock.withLock { pending.count }
        }

        func sleep(_ delay: TimeInterval) async throws {
            let id = lock.withLock {
                requested.append(delay)
                nextID += 1
                return nextID
            }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.withLock { pending.append((id, continuation)) }
                }
            } onCancel: {
                lock.withLock {
                    if let index = pending.firstIndex(where: { $0.id == id }) {
                        pending.remove(at: index).continuation.resume(throwing: CancellationError())
                    }
                }
            }
        }

        func fire() {
            let waiting = lock.withLock {
                let all = pending
                pending = []
                return all
            }
            waiting.forEach { $0.continuation.resume() }
        }
    }

    /// Computations that report `count` as the word count and sample count, so
    /// a result identifies the history it was computed for, and that stay
    /// valid until `expiry(now)`.
    private nonisolated static func fakeComputations(
        recorder: Recorder, gate: Gate?, expiry: @escaping @Sendable (Date) -> Date?
    ) -> (summarize: InsightsStore.Summarize, computeCoach: InsightsStore.ComputeCoach) {
        (
            { key, now in
                recorder.recordSummary(key)
                await gate?.wait(key)
                return InsightsSnapshot(
                    insights: HistoryInsights(wordCount: key.count, dictationTime: 0, estimatedTimeSaved: 0, perApp: []),
                    coachSampleCount: key.count, validUntil: expiry(now)
                )
            },
            { key, now in
                recorder.recordCoach(key)
                await gate?.wait(key)
                let trend = DictationCoachInsights.Trend(current: 0, previous: nil)
                return CoachSnapshot(
                    coach: DictationCoachInsights(
                        fillerWordRate: trend, selfCorrectionRate: trend, pace: trend, topCorrectedWords: [], sampleCount: key.count
                    ),
                    validUntil: expiry(now)
                )
            }
        )
    }

    private struct Rig {
        let store: InsightsStore
        let clock: FakeClock
        let recorder: Recorder
        let gate: Gate
        let sleeper: Sleeper
    }

    private func makeRig(expiry: @escaping @Sendable (Date) -> Date? = { _ in nil }) -> Rig {
        let clock = FakeClock(base)
        let recorder = Recorder()
        let gate = Gate()
        let sleeper = Sleeper()
        let computations = Self.fakeComputations(recorder: recorder, gate: gate, expiry: expiry)
        let store = InsightsStore(
            now: { clock.current }, sleep: { try await sleeper.sleep($0) },
            summarize: computations.summarize, computeCoach: computations.computeCoach
        )
        return Rig(store: store, clock: clock, recorder: recorder, gate: gate, sleeper: sleeper)
    }

    /// Valid until `cutoff`, then never expiring: a result computed before it
    /// reports `cutoff`, one computed after it reports nothing.
    private nonisolated static func validUntil(_ cutoff: Date) -> @Sendable (Date) -> Date? {
        { now in now < cutoff ? cutoff : nil }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 2000 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    // MARK: - Reuse

    @Test func repeatedRefreshesOfUnchangedHistoryComputeOnce() async {
        let rig = makeRig()
        for _ in 0 ..< 6 {
            await rig.store.refresh(for: key(3))
        }
        #expect(rig.store.snapshot?.insights.wordCount == 3)
        #expect(rig.recorder.summaryCount == 1)
    }

    @Test func aChangedHistoryRecomputes() async {
        let rig = makeRig()
        await rig.store.refresh(for: key(3))
        await rig.store.refresh(for: key(5))
        await rig.store.refresh(for: key(2))
        #expect(rig.store.snapshot?.insights.wordCount == 2)
        #expect(rig.recorder.summaryCount == 3)
    }

    @Test func aResultIsReusedUntilItsExpiryThenRecomputed() async {
        let rig = makeRig(expiry: { $0.addingTimeInterval(100) })
        await rig.store.refresh(for: key(3))
        rig.clock.advance(by: 99)
        await rig.store.refresh(for: key(3))
        #expect(rig.recorder.summaryCount == 1)

        rig.clock.advance(by: 1)
        await rig.store.refresh(for: key(3))
        #expect(rig.recorder.summaryCount == 2, "at exactly validUntil the result is no longer fresh")
    }

    // MARK: - Overtaken requests

    /// A → B → A: B was still computing when the cached A was shown again; B
    /// finishing afterwards must not overwrite A.
    @Test func aCacheHitSupersedesWhatIsStillInFlight() async {
        let rig = makeRig()
        await rig.store.refresh(for: key(19))
        await rig.gate.hold(key(40))

        let inFlight = Task { await rig.store.refresh(for: key(40)) }
        await waitUntil { rig.recorder.summaryRequests.contains(key(40)) }
        await rig.store.refresh(for: key(19)) // cache hit
        await rig.gate.release(key(40))
        await inFlight.value

        #expect(rig.store.snapshot?.insights.wordCount == 19)
    }

    @Test func aCacheHitSupersedesAnInFlightCoachToo() async {
        let rig = makeRig()
        await rig.store.refresh(for: key(19))
        await rig.store.loadCoach(for: key(19))
        await rig.gate.hold(key(40))

        let inFlight = Task { await rig.store.loadCoach(for: key(40)) }
        await waitUntil { rig.recorder.coachCount == 2 }
        await rig.store.loadCoach(for: key(19)) // cache hit
        await rig.gate.release(key(40))
        await inFlight.value

        #expect(rig.store.coach?.sampleCount == 19)
    }

    @Test func anOlderSlowerResultNeverOverwritesANewerOne() async {
        let rig = makeRig()
        await rig.gate.hold(key(3))

        let slow = Task { await rig.store.refresh(for: key(3)) }
        await waitUntil { rig.recorder.summaryCount == 1 }
        await rig.store.refresh(for: key(5))
        await rig.gate.release(key(3))
        await slow.value

        #expect(rig.store.snapshot?.insights.wordCount == 5)
    }

    // MARK: - Staying current while open

    @Test func anOpenLibraryRecomputesWhenTheResultExpires() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        rig.store.setObserving(true)
        await rig.store.refresh(for: key(3))
        await waitUntil { rig.sleeper.pendingCount == 1 }
        #expect(rig.sleeper.requestedDelays == [100])
        #expect(rig.recorder.summaryCount == 1)

        rig.clock.advance(by: 100)
        rig.sleeper.fire()
        await waitUntil { rig.recorder.summaryCount == 2 }
        #expect(rig.recorder.summaryCount == 2, "expiry must trigger a refresh without any history change")
        #expect(rig.recorder.summaryRequests == [key(3), key(3)])
    }

    @Test func aLoadedCoachIsRefreshedAtItsExpiryButAnUnloadedOneIsNot() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        rig.store.setObserving(true)
        await rig.store.refresh(for: key(3))
        await rig.store.loadCoach(for: key(3))
        await waitUntil { rig.sleeper.pendingCount == 1 }
        rig.clock.advance(by: 100)
        rig.sleeper.fire()
        await waitUntil { rig.recorder.summaryCount == 2 && rig.recorder.coachCount == 2 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rig.recorder.summaryCount == 2)
        #expect(rig.recorder.coachCount == 2, "one recompute of each, not a duplicate")

        let other = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        other.store.setObserving(true)
        await other.store.refresh(for: key(3))
        await waitUntil { other.sleeper.pendingCount == 1 }
        other.clock.advance(by: 100)
        other.sleeper.fire()
        await waitUntil { other.recorder.summaryCount == 2 }
        #expect(other.recorder.coachCount == 0, "the coach is expensive: never computed for a view that hasn't asked for it")
    }

    @Test func aClosedLibraryDoesNotWakeItself() async {
        let rig = makeRig(expiry: { $0.addingTimeInterval(100) })
        await rig.store.refresh(for: key(3))
        #expect(rig.sleeper.requestedDelays.isEmpty)

        rig.store.setObserving(true)
        await waitUntil { rig.sleeper.pendingCount == 1 }
        rig.store.setObserving(false)
        rig.clock.advance(by: 100)
        rig.sleeper.fire()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rig.recorder.summaryCount == 1)
    }

    /// A result that expired while it was still being computed is replaced
    /// straight away instead of being treated as current.
    @Test func aResultThatExpiredMidComputationIsRecomputedImmediately() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(10)))
        rig.store.setObserving(true)
        await rig.gate.hold(key(3))

        let refreshing = Task { await rig.store.refresh(for: key(3)) }
        await waitUntil { rig.recorder.summaryCount == 1 }
        rig.clock.advance(by: 20) // the validity (10 s) runs out mid-computation
        await rig.gate.release(key(3))
        await refreshing.value

        await waitUntil { rig.recorder.summaryCount == 2 }
        #expect(rig.recorder.summaryCount == 2)
        #expect(rig.sleeper.requestedDelays.isEmpty, "already expired: recompute now, don't sleep")
    }
}
