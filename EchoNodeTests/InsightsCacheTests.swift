@testable import EchoNode
import Foundation
import Testing

/// `InsightsCache` memoization: history changes and coach window boundaries
/// invalidate it, nothing else does. A counting `compute` closure proves
/// recomputation (or the lack of it) directly rather than inferring it from
/// equal outputs.
@MainActor
struct InsightsCacheTests {
    private let day: TimeInterval = 24 * 60 * 60

    /// A clock the test advances by hand.
    private final class FakeClock {
        var current: Date
        init(_ start: Date) {
            current = start
        }

        func advance(by interval: TimeInterval) {
            current = current.addingTimeInterval(interval)
        }
    }

    private func entry(text: String = "one two three", timestamp: Date, duration: TimeInterval = 2) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: text, rawText: text, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: "parakeet"
        )
    }

    /// A cache whose real computation is wrapped in a call counter.
    private func countingCache(clock: FakeClock) -> (cache: InsightsCache, computeCount: () -> Int) {
        var count = 0
        let cache = InsightsCache(now: { clock.current }, compute: { entries, now in
            count += 1
            return InsightsSnapshot.compute(from: entries, now: now)
        })
        return (cache, { count })
    }

    @Test func firstSnapshotAlwaysComputesEvenForEmptyHistory() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        #expect(cache.snapshot(newestFirst: []).insights.wordCount == 0)
        #expect(computeCount() == 1)
    }

    @Test func repeatedSnapshotsOfUnchangedHistoryDoNotRecompute() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        let entries = [entry(timestamp: clock.current)]

        #expect(cache.snapshot(newestFirst: entries).insights.wordCount == 3)
        for _ in 0 ..< 5 {
            #expect(cache.snapshot(newestFirst: entries).insights.wordCount == 3)
        }
        #expect(computeCount() == 1, "five more renders over unchanged history must reuse the first snapshot")
    }

    @Test func timePassingInsideTheSameWindowsDoesNotRecompute() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        let entries = [entry(timestamp: clock.current)]
        _ = cache.snapshot(newestFirst: entries)

        clock.advance(by: 10 * day)
        _ = cache.snapshot(newestFirst: entries)
        #expect(computeCount() == 1, "the entry is still inside the current window ten days later")
    }

    @Test func addingAnEntryRecomputes() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        let first = entry(text: "one two three", timestamp: clock.current.addingTimeInterval(-10))
        #expect(cache.snapshot(newestFirst: [first]).insights.wordCount == 3)

        // `HistoryStore.record` always stamps the new row with the current time.
        let second = entry(text: "four five", timestamp: clock.current)
        #expect(cache.snapshot(newestFirst: [second, first]).insights.wordCount == 5)
        #expect(computeCount() == 2)
    }

    @Test func deletingTheNewestEntryRecomputes() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        let older = entry(text: "one two three", timestamp: clock.current.addingTimeInterval(-10))
        let newest = entry(text: "four five", timestamp: clock.current)
        #expect(cache.snapshot(newestFirst: [newest, older]).insights.wordCount == 5)

        #expect(cache.snapshot(newestFirst: [older]).insights.wordCount == 3)
        #expect(computeCount() == 2)
    }

    @Test func deletingANonNewestEntryLeavesTheNewestTimestampButStillRecomputes() {
        // The risky case: the newest timestamp is unchanged, so `count` alone
        // has to be the signal.
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        let toDelete = entry(text: "one two three", timestamp: clock.current.addingTimeInterval(-10))
        let newest = entry(text: "four five", timestamp: clock.current)
        #expect(cache.snapshot(newestFirst: [newest, toDelete]).insights.wordCount == 5)

        #expect(cache.snapshot(newestFirst: [newest]).insights.wordCount == 2)
        #expect(computeCount() == 2)
    }

    @Test func deletingAllEntriesResetsToEmpty() {
        let clock = FakeClock(Date())
        let cache = InsightsCache(now: { clock.current })
        #expect(cache.snapshot(newestFirst: [entry(timestamp: clock.current)]).insights.wordCount == 3)
        #expect(cache.snapshot(newestFirst: []).insights.wordCount == 0)
    }

    @Test func crossingTheThirtyDayBoundaryRecomputesWithoutAnyHistoryChange() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        // Ten words in ten seconds: 60 words/min, 29 days old.
        let old = entry(
            text: "one two three four five six seven eight nine ten",
            timestamp: clock.current.addingTimeInterval(-29 * day), duration: 10
        )
        let entries = [old]
        #expect(cache.snapshot(newestFirst: entries).coach.pace.current == 60)

        clock.advance(by: 2 * day)
        let aged = cache.snapshot(newestFirst: entries)
        #expect(computeCount() == 2, "the entry left the current window; the cached coach was out of date")
        #expect(aged.coach.pace.current == 0)
        #expect(aged.coach.pace.previous == 60, "it is now the previous window")
    }

    @Test func historyThatCanNeverAgeOutNeverExpires() {
        let clock = FakeClock(Date())
        let (cache, computeCount) = countingCache(clock: clock)
        // Past both windows: no future boundary to cross.
        let ancient = [entry(timestamp: clock.current.addingTimeInterval(-90 * day))]
        _ = cache.snapshot(newestFirst: ancient)
        clock.advance(by: 365 * day)
        _ = cache.snapshot(newestFirst: ancient)
        #expect(computeCount() == 1)
    }
}
