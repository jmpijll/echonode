@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// `InsightsEngine` and `InsightsStore` against real (in-memory) stored
/// history: the engine reads it itself, off the main thread, and cached results
/// agree with fresh ones around the coach window boundaries.
@MainActor
struct InsightsEngineTests {
    private let day: TimeInterval = 24 * 60 * 60
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeContainer(_ entries: [DictationHistoryEntry]) throws -> ModelContainer {
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        entries.forEach { container.mainContext.insert($0) }
        try container.mainContext.save()
        return container
    }

    private func entry(text: String = "one two three", timestamp: Date, duration: TimeInterval = 10) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: text, rawText: text, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: "parakeet"
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 3000 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func historyKey(_ entries: [DictationHistoryEntry]) -> HistoryKey {
        HistoryKey(count: entries.count, newestTimestamp: entries.map(\.timestamp).max())
    }

    @Test func theEngineReadsHistoryItselfAndOffTheMainThread() async throws {
        let recorder = Recorder()
        let entries = [
            entry(text: "um one two three", timestamp: base),
            entry(text: "four five", timestamp: base.addingTimeInterval(-60))
        ]
        let container = try makeContainer(entries)
        let engine = InsightsEngine(container: container, didStartWork: recorder.engineStartedWork)
        let key = historyKey(entries)

        let snapshot = try await engine.summary(for: key, now: base)
        let coach = try await engine.coach(for: key, now: base)

        #expect(snapshot.insights.wordCount == 6)
        #expect(coach.coach.sampleCount == 2)
        #expect(recorder.alwaysRanOffTheMainThread)
    }

    /// Undoing a cleanup rewrites a row's text without changing the row count or
    /// the newest timestamp; the edit counter in the key is what makes the
    /// engine read the history again.
    @Test func anUndoneCleanupChangesTheWordCountOnceTheKeyCarriesTheEdit() async throws {
        let container = try makeContainer([])
        let history = HistoryStore(context: container.mainContext)
        let recorded = history.record(
            text: "One, two, three, four.", rawText: "um one two", targetAppBundleID: nil, duration: 10, engine: "parakeet"
        )
        let engine = InsightsEngine(container: container, didStartWork: {})
        func key() -> HistoryKey {
            HistoryKey(count: 1, newestTimestamp: recorded.timestamp, edits: history.textEdits)
        }
        let polished = try await engine.summary(for: key(), now: Date())
        #expect(polished.insights.wordCount == 4)

        history.markCleanupUndone(recorded)
        let stale = try await engine.summary(for: HistoryKey(count: 1, newestTimestamp: recorded.timestamp), now: Date())
        let fresh = try await engine.summary(for: key(), now: Date())

        #expect(stale.insights.wordCount == 4, "without the edit counter the cached polished count is served")
        #expect(fresh.insights.wordCount == 3)
    }

    @Test func theStoreFillsInOnceTheEngineFinishes() async throws {
        let entries = [entry(timestamp: base)]
        let container = try makeContainer(entries)
        let sleeper = Sleeper() // never fired: the store just waits for the entries to expire
        let store = InsightsStore(container: container, now: { base }, sleep: { try await sleeper.sleep($0) })

        store.update(historyKey: historyKey(entries), coachDemanded: true)
        // The main actor stays free while the engine works.
        #expect(store.snapshot == nil)
        await waitUntil { store.coach != nil }
        #expect(store.snapshot?.insights.wordCount == 3)
        #expect(store.coach?.sampleCount == 1)
        store.stop()
    }

    /// While the Library stays open the store follows time on its own: at each
    /// coach window boundary its result matches a fresh computation.
    @Test func theStoreFollowsEveryBoundaryAndMatchesAFreshComputation() async throws {
        let clock = FakeClock(base)
        let sleeper = Sleeper()
        let entries = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in
            entry(timestamp: base.addingTimeInterval(-(30 * day - 10)))
        }
        let container = try makeContainer(entries)
        let store = InsightsStore(container: container, now: { clock.current }, sleep: { try await sleeper.sleep($0) })
        let fresh = InsightsEngine(container: container)
        let key = historyKey(entries)

        store.update(historyKey: key, coachDemanded: false)
        var boundaries = 0
        // Each round: wait until the store is waiting for the next expiry (or
        // has nothing left to wait for), then jump the clock to that instant.
        while true {
            await waitUntil { store.snapshot != nil && (sleeper.pendingCount == 1 || store.snapshot?.validUntil == nil) }
            guard let validUntil = store.snapshot?.validUntil else { break }
            clock.current = validUntil
            sleeper.fire()
            await waitUntil { store.snapshot?.validUntil != validUntil }
            let fresh = try await fresh.summary(for: key, now: clock.current)
            #expect(store.snapshot?.coachSampleCount == fresh.coachSampleCount, "at boundary \(boundaries)")
            #expect(store.snapshot?.validUntil == fresh.validUntil, "at boundary \(boundaries)")
            boundaries += 1
            if boundaries > 5 {
                break
            }
        }
        #expect(boundaries == 2, "the 10 s mark (current → previous) and the 30 d + 10 s mark (previous → out)")
        #expect(store.snapshot?.coachSampleCount == 0)
        #expect(store.snapshot?.validUntil == nil)
        store.stop()
    }

    @Test func eachEntrysLanguageIsDetectedOnceAcrossRecomputes() async throws {
        let detections = DetectionCounter()
        let entries = (0 ..< 5).map { entry(text: "um hello number \($0)", timestamp: base, duration: 10) }
        let container = try makeContainer(entries)
        let engine = InsightsEngine(container: container, detect: { text in
            detections.record()
            return DictationCoachInsights.detectedLanguage(text)
        })
        let key = historyKey(entries)

        _ = try await engine.coach(for: key, now: base)
        #expect(detections.count == 5)
        _ = try await engine.coach(for: key, now: base.addingTimeInterval(day))
        #expect(detections.count == 5, "an entry whose text hasn't changed is not recognized again")

        container.mainContext.insert(entry(text: "um one more", timestamp: base.addingTimeInterval(1), duration: 10))
        try container.mainContext.save()
        _ = try await engine.coach(for: HistoryKey(count: 6, newestTimestamp: base.addingTimeInterval(1)), now: base)
        #expect(detections.count == 6, "only the new entry is recognized")
    }

    @Test func aFetchFailureThrowsAndDoesNotCacheAnEmptyHistory() async throws {
        struct FetchError: Error {}
        let shouldFail = FailureToggle(initiallyFailing: true)
        let entries = [entry(text: "one two three", timestamp: base)]
        let container = try makeContainer(entries)
        let engine = InsightsEngine(container: container, fetchEntries: { container in
            if shouldFail.isFailing {
                throw FetchError()
            }
            return try InsightsEngine.defaultFetchEntries(container)
        })
        let key = historyKey(entries)

        await #expect(throws: FetchError.self) {
            _ = try await engine.summary(for: key, now: base)
        }
        await #expect(throws: FetchError.self) {
            _ = try await engine.coach(for: key, now: base)
        }

        // Because the failed fetch was not cached as empty, a subsequent call
        // for the same key succeeds once the store recovers.
        shouldFail.isFailing = false
        let recovered = try await engine.summary(for: key, now: base)
        #expect(recovered.insights.wordCount == 3)
    }

    private final nonisolated class FailureToggle: @unchecked Sendable {
        private let lock = NSLock()
        private var failing: Bool

        init(initiallyFailing: Bool) {
            failing = initiallyFailing
        }

        var isFailing: Bool {
            get { lock.withLock { failing } }
            set { lock.withLock { failing = newValue } }
        }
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
