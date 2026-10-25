@testable import EchoNode
import Foundation
import Testing

/// `InsightsStore`: the stats are computed off the main actor, reused until
/// history changes or a coach window boundary passes, and never block the
/// list from rendering. Counting closures prove recomputation (or its
/// absence) directly rather than inferring it from equal outputs.
@MainActor
struct InsightsStoreTests {
    private let day: TimeInterval = 24 * 60 * 60

    private final class FakeClock {
        var current: Date
        init(_ start: Date) {
            current = start
        }

        func advance(by interval: TimeInterval) {
            current = current.addingTimeInterval(interval)
        }
    }

    /// Thread-safe tally of what the injected computations did and where.
    private final nonisolated class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var summaries = 0
        private var coaches = 0
        private var offMain = true

        /// Passed to the engine: records where its work actually runs.
        var engineStartedWork: @Sendable () -> Void {
            { [self] in lock.withLock { offMain = offMain && !Thread.isMainThread } }
        }

        var summaryCount: Int {
            lock.withLock { summaries }
        }

        var coachCount: Int {
            lock.withLock { coaches }
        }

        var alwaysRanOffTheMainThread: Bool {
            lock.withLock { offMain }
        }

        func recordSummary() {
            lock.withLock { summaries += 1 }
        }

        func recordCoach() {
            lock.withLock { coaches += 1 }
        }
    }

    /// Suspends computations until the test lets them through.
    private actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if isOpen {
                return
            }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    private func entry(text: String = "one two three", timestamp: Date, duration: TimeInterval = 2) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: text, rawText: text, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: "parakeet"
        )
    }

    /// The real engine's computations, wrapped to tally each call. Built in a
    /// nonisolated context so the closures aren't pinned to the main actor
    /// and "ran off the main thread" measures the store's real hand-off.
    private nonisolated static func tallied(
        _ recorder: Recorder, gate: Gate?
    ) -> (summarize: InsightsStore.Summarize, computeCoach: InsightsStore.ComputeCoach) {
        let engine = InsightsEngine(didStartWork: recorder.engineStartedWork)
        return (
            { entries, now, names in
                recorder.recordSummary()
                await gate?.wait()
                return await engine.summary(of: entries, now: now, displayNames: names)
            },
            { entries, now in
                recorder.recordCoach()
                return await engine.coach(of: entries, now: now)
            }
        )
    }

    private func makeStore(clock: FakeClock, recorder: Recorder, gate: Gate? = nil) -> InsightsStore {
        let computations = Self.tallied(recorder, gate: gate)
        return InsightsStore(
            now: { clock.current }, summarize: computations.summarize, computeCoach: computations.computeCoach
        )
    }

    // MARK: - Reuse

    @Test func repeatedRefreshesOfUnchangedHistoryComputeOnce() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let entries = [entry(timestamp: clock.current)]

        for _ in 0 ..< 6 {
            await store.refresh(newestFirst: entries)
        }
        #expect(store.snapshot?.insights.wordCount == 3)
        #expect(recorder.summaryCount == 1, "five more refreshes over unchanged history must reuse the first result")
    }

    @Test func timePassingInsideTheSameWindowsDoesNotRecompute() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let entries = [entry(timestamp: clock.current)]
        await store.refresh(newestFirst: entries)

        clock.advance(by: 10 * day)
        await store.refresh(newestFirst: entries)
        #expect(recorder.summaryCount == 1)
    }

    @Test func addingAndDeletingEntriesRecompute() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let older = entry(text: "one two three", timestamp: clock.current.addingTimeInterval(-10))
        await store.refresh(newestFirst: [older])
        #expect(store.snapshot?.insights.wordCount == 3)

        let newest = entry(text: "four five", timestamp: clock.current)
        await store.refresh(newestFirst: [newest, older])
        #expect(store.snapshot?.insights.wordCount == 5)

        // Deleting a row that is not the newest leaves the newest timestamp
        // alone; the count has to be the signal.
        await store.refresh(newestFirst: [newest])
        #expect(store.snapshot?.insights.wordCount == 2)

        await store.refresh(newestFirst: [])
        #expect(store.snapshot?.insights.wordCount == 0)
        #expect(recorder.summaryCount == 4)
    }

    // MARK: - Time

    @Test func crossingAWindowBoundaryRecomputesWithoutAnyHistoryChange() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let dictations = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in
            entry(timestamp: clock.current.addingTimeInterval(-29 * day), duration: 10)
        }
        await store.refresh(newestFirst: dictations)
        #expect(store.snapshot?.coachHasEnoughData == true)

        clock.advance(by: 2 * day)
        await store.refresh(newestFirst: dictations)
        #expect(recorder.summaryCount == 2, "the entries left the current window; the cached result was out of date")
        #expect(store.snapshot?.coachHasEnoughData == false)
    }

    /// An entry exactly on a window boundary must not leave the cache a full
    /// window stale: results reused at every instant agree with a fresh
    /// computation at that instant.
    @Test func cachedResultsAgreeWithFreshOnesAroundEveryBoundary() async {
        let start = Date()
        let clock = FakeClock(start)
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let ageAtStart: TimeInterval = 30 * day - 10
        let dictations = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in
            entry(timestamp: start.addingTimeInterval(-ageAtStart), duration: 10)
        }
        let engine = InsightsEngine()

        // Just before, exactly at, and just after the current→previous
        // boundary (10 s in) and the previous→out boundary (30 days + 10 s in).
        let offsets: [TimeInterval] = [0, 9, 10, 11, 30 * day + 9, 30 * day + 10, 30 * day + 11]
        for offset in offsets {
            clock.current = start.addingTimeInterval(offset)
            await store.refresh(newestFirst: dictations)
            let fresh = await engine.summary(of: dictations.map(InsightsEntry.init), now: clock.current, displayNames: [:])
            #expect(store.snapshot?.coachSampleCount == fresh.coachSampleCount, "at +\(offset)s")
            #expect(store.snapshot?.validUntil == fresh.validUntil, "at +\(offset)s")
        }
    }

    @Test func historyThatCanNeverAgeOutNeverExpires() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let ancient = [entry(timestamp: clock.current.addingTimeInterval(-90 * day))]
        await store.refresh(newestFirst: ancient)
        clock.advance(by: 365 * day)
        await store.refresh(newestFirst: ancient)
        #expect(recorder.summaryCount == 1)
    }

    // MARK: - Off the main actor

    @Test func theListIsNotBlockedWhileTheStatsCompute() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let gate = Gate()
        let store = makeStore(clock: clock, recorder: recorder, gate: gate)
        let entries = [entry(timestamp: clock.current)]

        let refreshing = Task { await store.refresh(newestFirst: entries) }
        // The computation is held open, yet this (main-actor) test keeps
        // running: the main actor — where the list renders — is not blocked,
        // and nothing is published until the result arrives.
        while recorder.summaryCount == 0 {
            await Task.yield()
        }
        #expect(store.snapshot == nil)

        await gate.open()
        await refreshing.value
        #expect(store.snapshot?.insights.wordCount == 3)
        #expect(recorder.alwaysRanOffTheMainThread)
    }

    @Test func aResultOvertakenByNewerHistoryIsDropped() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let gate = Gate()
        let store = makeStore(clock: clock, recorder: recorder, gate: gate)
        let first = [entry(text: "one two three", timestamp: clock.current.addingTimeInterval(-5))]
        let second = [entry(text: "four five", timestamp: clock.current)] + first

        let slow = Task { await store.refresh(newestFirst: first) }
        while recorder.summaryCount == 0 {
            await Task.yield()
        }
        let newer = Task { await store.refresh(newestFirst: second) }
        while recorder.summaryCount < 2 {
            await Task.yield()
        }
        await gate.open()
        await slow.value
        await newer.value
        #expect(store.snapshot?.insights.wordCount == 5, "the older, slower result must not overwrite the newer one")
    }

    // MARK: - Coach

    @Test func theCoachIsOnlyComputedOnceItIsAskedFor() async {
        let clock = FakeClock(Date())
        let recorder = Recorder()
        let store = makeStore(clock: clock, recorder: recorder)
        let entries = [entry(text: "um one two three", timestamp: clock.current, duration: 10)]

        await store.refresh(newestFirst: entries)
        #expect(recorder.coachCount == 0, "refreshing the strip must not run the expensive coach pass")
        #expect(store.coach == nil)

        await store.loadCoach(newestFirst: entries)
        await store.loadCoach(newestFirst: entries)
        #expect(recorder.coachCount == 1)
        #expect(store.coach?.sampleCount == 1)
        #expect(recorder.alwaysRanOffTheMainThread)

        await store.loadCoach(newestFirst: [entry(timestamp: clock.current)] + entries)
        #expect(recorder.coachCount == 2, "new history needs a new coach")
    }

    // MARK: - Language detection

    @Test func eachEntrysLanguageIsDetectedOnceAcrossRecomputes() async {
        let detections = DetectionCounter()
        let engine = InsightsEngine(detect: { text in
            detections.record()
            return DictationCoachInsights.detectedLanguage(text)
        })
        let now = Date()
        let models = (0 ..< 5).map { entry(text: "um hello number \($0)", timestamp: now, duration: 10) }
        let values = models.map(InsightsEntry.init)

        _ = await engine.coach(of: values, now: now)
        #expect(detections.count == 5)
        _ = await engine.coach(of: values, now: now.addingTimeInterval(day))
        #expect(detections.count == 5, "an entry whose text hasn't changed is not recognized again")

        let extra = InsightsEntry(entry(text: "um one more", timestamp: now, duration: 10))
        _ = await engine.coach(of: values + [extra], now: now)
        #expect(detections.count == 6, "only the new entry is recognized")
    }

    private final nonisolated class DetectionCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int {
            lock.withLock { value }
        }

        func record() {
            lock.withLock { value += 1 }
        }
    }
}
