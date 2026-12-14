@testable import EchoNode
import Foundation
import Testing

/// `InsightsStore`'s one cancel-and-replace task: whatever the trigger, the
/// newest input wins, nothing is published after a cancel, expiry restarts
/// the work (so a first Coach load always resolves), and releasing or
/// stopping the store ends the work. Fake clock, fake sleeper and gated
/// computations make each of those observable.
@MainActor
struct InsightsStoreTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func key(_ count: Int) -> HistoryKey {
        HistoryKey(count: count, newestTimestamp: base)
    }

    private nonisolated static func summaryName(_ key: HistoryKey) -> String {
        "summary-\(key.count)"
    }

    private nonisolated static func coachName(_ key: HistoryKey) -> String {
        "coach-\(key.count)"
    }

    /// Computations that report the key's count as the word count and sample
    /// count, so a result says which history it was computed for, and that stay
    /// valid until `expiry(now)`. Each notes whether its task had been
    /// cancelled by the time its gate opened.
    private nonisolated static func fakeComputations(
        recorder: Recorder, gate: ComputationGate, expiry: @escaping @Sendable (Date) -> Date?
    ) -> (summarize: InsightsStore.Summarize, computeCoach: InsightsStore.ComputeCoach) {
        (
            { key, now in
                recorder.recordSummary(key)
                await gate.wait(summaryName(key))
                recorder.recordCancellation(Task.isCancelled)
                return InsightsSnapshot(
                    insights: HistoryInsights(wordCount: key.count, dictationTime: 0, estimatedTimeSaved: 0, perApp: []),
                    coachSampleCount: key.count, validUntil: expiry(now)
                )
            },
            { key, now in
                recorder.recordCoach(key)
                await gate.wait(coachName(key))
                recorder.recordCancellation(Task.isCancelled)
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

    /// Valid until `cutoff`, then never expiring: a result computed before it
    /// reports `cutoff`, one computed after it reports nothing.
    private nonisolated static func validUntil(_ cutoff: Date) -> @Sendable (Date) -> Date? {
        { now in now < cutoff ? cutoff : nil }
    }

    private struct Rig {
        let store: InsightsStore
        let clock: FakeClock
        let recorder: Recorder
        let gate: ComputationGate
        let sleeper: Sleeper
    }

    private func makeRig(expiry: @escaping @Sendable (Date) -> Date? = { _ in nil }) -> Rig {
        let clock = FakeClock(base)
        let recorder = Recorder()
        let gate = ComputationGate()
        let sleeper = Sleeper()
        let computations = Self.fakeComputations(recorder: recorder, gate: gate, expiry: expiry)
        let store = InsightsStore(
            now: { clock.current }, sleep: { try await sleeper.sleep($0) },
            summarize: computations.summarize, computeCoach: computations.computeCoach
        )
        return Rig(store: store, clock: clock, recorder: recorder, gate: gate, sleeper: sleeper)
    }

    /// Yields until `condition` holds. The monotonic deadline is a failure
    /// bound only — no sleep length is a timing assumption.
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline {
            await Task.yield()
        }
    }

    // MARK: - Reuse

    @Test func repeatedTriggersForUnchangedHistoryComputeOnce() async {
        let rig = makeRig()
        for _ in 0 ..< 4 {
            rig.store.update(historyKey: key(3), coachDemanded: false)
            await rig.store.waitForWork()
        }
        #expect(rig.store.snapshot?.insights.wordCount == 3)
        #expect(rig.recorder.summaryCount == 1, "each trigger restarts the run, but a valid result is reused")
    }

    @Test func aChangedHistoryRecomputes() async {
        let rig = makeRig()
        for count in [3, 5, 2] {
            rig.store.update(historyKey: key(count), coachDemanded: false)
            await rig.store.waitForWork()
        }
        #expect(rig.store.snapshot?.insights.wordCount == 2)
        #expect(rig.recorder.summaryCount == 3)
    }

    @Test func aValidResultSurvivesARestartWhileItWaitsForItsExpiry() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await waitUntil { rig.sleeper.pendingCount == 1 }
        #expect(rig.sleeper.requestedDelays == [100])

        rig.clock.advance(by: 40)
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await waitUntil { rig.sleeper.requestedDelays.count == 2 }
        #expect(rig.recorder.summaryCount == 1)
        #expect(rig.sleeper.requestedDelays == [100, 60], "the old wait was replaced by one for the remaining time")
        #expect(rig.sleeper.pendingCount == 1)
    }

    // MARK: - The newest input wins

    /// A → B → A: B was still computing when the cached A was shown again.
    @Test func goingBackToAnEarlierHistoryEndsOnIt() async {
        let rig = makeRig()
        rig.store.update(historyKey: key(19), coachDemanded: false)
        await rig.store.waitForWork()
        await rig.gate.hold(Self.summaryName(key(40)))

        rig.store.update(historyKey: key(40), coachDemanded: false)
        await waitUntil { rig.recorder.summaryRequests.contains(key(40)) }
        rig.store.update(historyKey: key(19), coachDemanded: false)
        await rig.gate.release(Self.summaryName(key(40)))
        await rig.store.waitForWork()

        #expect(rig.store.snapshot?.insights.wordCount == 19)
        #expect(rig.recorder.summaryRequests == [key(19), key(40)], "A was reused, not recomputed")
    }

    @Test func aTriggerDuringACoachComputationEndsOnTheNewestInput() async {
        let rig = makeRig()
        await rig.gate.hold(Self.coachName(key(19)))
        rig.store.update(historyKey: key(19), coachDemanded: true)
        await waitUntil { rig.recorder.coachCount == 1 }

        rig.store.update(historyKey: key(40), coachDemanded: true)
        await rig.gate.release(Self.coachName(key(19)))
        await rig.store.waitForWork()

        #expect(rig.store.snapshot?.insights.wordCount == 40)
        #expect(rig.store.coach?.sampleCount == 40)
    }

    @Test func aSlowerOlderSummaryNeverOverwritesANewerOne() async {
        let rig = makeRig()
        await rig.gate.hold(Self.summaryName(key(3)))
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await waitUntil { rig.recorder.summaryCount == 1 }

        rig.store.update(historyKey: key(5), coachDemanded: false)
        await rig.gate.release(Self.summaryName(key(3)))
        await rig.store.waitForWork()

        #expect(rig.store.snapshot?.insights.wordCount == 5)
    }

    // MARK: - Coach

    @Test func theCoachIsOnlyComputedWhileItIsDemanded() async {
        let rig = makeRig()
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await rig.store.waitForWork()
        #expect(rig.recorder.coachCount == 0)
        #expect(rig.store.coach == nil)
        #expect(!rig.store.isLoadingCoach)

        rig.store.update(historyKey: key(3), coachDemanded: true)
        #expect(rig.store.isLoadingCoach)
        await rig.store.waitForWork()
        #expect(rig.recorder.coachCount == 1)
        #expect(rig.recorder.summaryCount == 1)
        #expect(!rig.store.isLoadingCoach)

        rig.store.update(historyKey: key(3), coachDemanded: true)
        await rig.store.waitForWork()
        #expect(rig.recorder.coachCount == 1, "a valid Coach is reused")
    }

    // MARK: - Expiry while open

    @Test func expiryWhileOpenRefreshesBothSnapshots() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        rig.store.update(historyKey: key(3), coachDemanded: true)
        await waitUntil { rig.sleeper.pendingCount == 1 }
        #expect(rig.recorder.summaryCount == 1)
        #expect(rig.recorder.coachCount == 1)

        rig.clock.advance(by: 100)
        rig.sleeper.fire()
        await rig.store.waitForWork()

        #expect(rig.recorder.summaryCount == 2, "no history change, yet the summary was refreshed")
        #expect(rig.recorder.coachCount == 2, "and so was the Coach")
        #expect(rig.store.snapshot?.validUntil == nil)
    }

    @Test func expiryDuringTheFirstCoachLoadStillEndsWithACoach() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        await rig.gate.hold(Self.coachName(key(3)))
        rig.store.update(historyKey: key(3), coachDemanded: true)
        await waitUntil { rig.recorder.coachCount == 1 }
        #expect(rig.store.isLoadingCoach)

        rig.clock.advance(by: 100) // the 100 s validity runs out mid-load
        await rig.gate.release(Self.coachName(key(3)))
        await rig.store.waitForWork()

        #expect(rig.store.coach != nil)
        #expect(!rig.store.isLoadingCoach, "the spinner must resolve")
        #expect(rig.recorder.summaryCount == 2)
        #expect(rig.recorder.coachCount == 2, "the expired result was replaced at once")
        #expect(rig.sleeper.requestedDelays.isEmpty, "already expired: recompute now, don't sleep")
    }

    // MARK: - Cancellation

    /// The test double itself: a sleep started by an already-cancelled task
    /// must end at once, not stay pending forever.
    @Test func theTestSleeperEndsAnAlreadyCancelledSleep() async {
        let sleeper = Sleeper()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await (try? sleeper.sleep(10)) == nil
        }
        #expect(await task.value, "the sleep threw CancellationError")
        #expect(sleeper.pendingCount == 0)
    }

    @Test func stoppingEndsTheWaitAndNothingRunsAgain() async {
        let rig = makeRig(expiry: Self.validUntil(base.addingTimeInterval(100)))
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await waitUntil { rig.sleeper.pendingCount == 1 }

        rig.store.stop()
        await rig.store.waitForWork()
        #expect(rig.sleeper.pendingCount == 0, "the sleep was cancelled")
        rig.clock.advance(by: 100)
        rig.sleeper.fire()
        await rig.store.waitForWork()
        #expect(rig.recorder.summaryCount == 1)
    }

    @Test func aCancelledRunNeverPublishes() async {
        let rig = makeRig()
        await rig.gate.hold(Self.summaryName(key(3)))
        rig.store.update(historyKey: key(3), coachDemanded: false)
        await waitUntil { rig.recorder.summaryCount == 1 }

        rig.store.stop()
        await rig.gate.release(Self.summaryName(key(3)))
        await rig.store.waitForWork()

        #expect(rig.recorder.cancellationsSeen == [true], "the computation finished after being cancelled")
        #expect(rig.store.snapshot == nil, "…and its result was dropped")
    }

    @Test func releasingTheStoreCancelsItsWork() async {
        let recorder = Recorder()
        let gate = ComputationGate()
        let clock = FakeClock(base)
        let computations = Self.fakeComputations(recorder: recorder, gate: gate, expiry: { _ in nil })
        weak var weakStore: InsightsStore?
        await gate.hold(Self.summaryName(key(3)))
        do {
            let store = InsightsStore(
                now: { clock.current }, sleep: { try await Sleeper().sleep($0) }, summarize: computations.summarize,
                computeCoach: computations.computeCoach
            )
            weakStore = store
            store.update(historyKey: key(3), coachDemanded: false)
            await waitUntil { recorder.summaryCount == 1 }
        }

        #expect(weakStore == nil, "the running work holds the store weakly, so letting go of it releases it")
        await gate.release(Self.summaryName(key(3)))
        await waitUntil { recorder.cancellationsSeen.count == 1 }
        #expect(recorder.cancellationsSeen == [true], "releasing the store cancelled the in-flight run")
    }

    // MARK: - Fetch failures

    @Test func aFetchFailureSetsLastLoadFailedAndPreservesPreviousSnapshotInsteadOfReportingZeroes() async {
        struct FetchError: Error {}
        let clock = FakeClock(base)
        let shouldFail = FailureFlag()
        let store = InsightsStore(
            now: { clock.current },
            sleep: { _ in },
            summarize: { key, _ in
                if shouldFail.value {
                    throw FetchError()
                }
                return InsightsSnapshot(
                    insights: HistoryInsights(wordCount: key.count * 10, dictationTime: 5, estimatedTimeSaved: 2, perApp: []),
                    coachSampleCount: key.count, validUntil: nil
                )
            },
            computeCoach: { key, _ in
                if shouldFail.value {
                    throw FetchError()
                }
                let trend = DictationCoachInsights.Trend(current: 0, previous: nil)
                return CoachSnapshot(
                    coach: DictationCoachInsights(
                        fillerWordRate: trend, selfCorrectionRate: trend, pace: trend, topCorrectedWords: [], sampleCount: key.count
                    ),
                    validUntil: nil
                )
            }
        )

        store.update(historyKey: key(3), coachDemanded: false)
        await store.waitForWork()
        #expect(store.snapshot?.insights.wordCount == 30)
        #expect(!store.lastLoadFailed)

        shouldFail.value = true
        store.update(historyKey: key(4), coachDemanded: true)
        await store.waitForWork()
        #expect(store.lastLoadFailed)
        #expect(store.snapshot?.insights.wordCount == 30, "a fetch failure never overwrites good stats with zeroes")
        #expect(!store.isLoadingCoach, "a failed coach load does not spin forever")

        shouldFail.value = false
        store.update(historyKey: key(4), coachDemanded: true)
        await store.waitForWork()
        #expect(!store.lastLoadFailed)
        #expect(store.snapshot?.insights.wordCount == 40)
        #expect(store.coach?.sampleCount == 4)
    }

    private final nonisolated class FailureFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false

        var value: Bool {
            get { lock.withLock { flag } }
            set { lock.withLock { flag = newValue } }
        }
    }
}
