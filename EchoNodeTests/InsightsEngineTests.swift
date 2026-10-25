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

        let snapshot = await engine.summary(for: key, now: base)
        let coach = await engine.coach(for: key, now: base)

        #expect(snapshot.insights.wordCount == 6)
        #expect(coach.coach.sampleCount == 2)
        #expect(recorder.alwaysRanOffTheMainThread)
    }

    @Test func theStoreFillsInOnceTheEngineFinishesWithoutBlockingTheMainActor() async throws {
        let entries = [entry(timestamp: base)]
        let container = try makeContainer(entries)
        let store = InsightsStore(container: container, now: { base })
        let key = historyKey(entries)

        let refreshing = Task { await store.refresh(for: key) }
        // The main actor stays free to run this test while the engine works.
        #expect(store.snapshot == nil || store.snapshot?.insights.wordCount == 3)
        await refreshing.value
        #expect(store.snapshot?.insights.wordCount == 3)
    }

    /// Cached results agree with fresh ones at every instant around both
    /// coach window boundaries, against real stored entries.
    @Test func cachedResultsAgreeWithFreshOnesAroundEveryBoundary() async throws {
        let clock = FakeClock(base)
        let entries = (0 ..< DictationCoachInsights.minimumSampleCount).map { _ in
            entry(timestamp: base.addingTimeInterval(-(30 * day - 10)))
        }
        let container = try makeContainer(entries)
        let store = InsightsStore(container: container, now: { clock.current })
        let fresh = InsightsEngine(container: container)
        let key = historyKey(entries)

        for offset in [0, 9, 10, 11, 30 * day + 9, 30 * day + 10, 30 * day + 11] as [TimeInterval] {
            clock.current = base.addingTimeInterval(offset)
            await store.refresh(for: key)
            let expected = await fresh.summary(for: key, now: clock.current)
            #expect(store.snapshot?.coachSampleCount == expected.coachSampleCount, "at +\(offset)s")
            #expect(store.snapshot?.validUntil == expected.validUntil, "at +\(offset)s")
        }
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

        _ = await engine.coach(for: key, now: base)
        #expect(detections.count == 5)
        _ = await engine.coach(for: key, now: base.addingTimeInterval(day))
        #expect(detections.count == 5, "an entry whose text hasn't changed is not recognized again")

        container.mainContext.insert(entry(text: "um one more", timestamp: base.addingTimeInterval(1), duration: 10))
        try container.mainContext.save()
        _ = await engine.coach(for: HistoryKey(count: 6, newestTimestamp: base.addingTimeInterval(1)), now: base)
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
