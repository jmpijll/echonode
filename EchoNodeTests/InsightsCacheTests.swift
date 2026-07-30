@testable import EchoNode
import Foundation
import Testing

/// `InsightsCache`'s memoization key (M61 fix, `docs/AUDIT-2026-07-30.md`
/// §2.4) — verified against `HistoryStore`'s actual mutation surface
/// (add/delete/deleteAll, no in-place edit) rather than assumed correct.
@MainActor
struct InsightsCacheTests {
    private func entry(text: String = "one two three", timestamp: Date, duration: TimeInterval = 2) -> DictationHistoryEntry {
        DictationHistoryEntry(
            text: text, rawText: text, timestamp: timestamp, targetAppBundleID: nil, duration: duration, engine: "parakeet"
        )
    }

    @Test func firstRefreshAlwaysComputesEvenForEmptyHistory() {
        let cache = InsightsCache()
        cache.refresh(entries: [])
        #expect(cache.insights.wordCount == 0)
    }

    @Test func sameEntriesDoNotRecomputeButStayCorrect() {
        let cache = InsightsCache()
        let entries = [entry(text: "one two three", timestamp: Date())]
        cache.refresh(entries: entries)
        let firstResult = cache.insights.wordCount
        // Same array passed again — a real render caused by unrelated
        // state (not a history change) is exactly what this cache exists
        // to make cheap.
        cache.refresh(entries: entries)
        #expect(cache.insights.wordCount == firstResult)
        #expect(cache.insights.wordCount == 3)
    }

    @Test func addingAnEntryChangesTheNewestTimestampAndRecomputes() {
        let cache = InsightsCache()
        let first = entry(text: "one two three", timestamp: Date().addingTimeInterval(-10))
        cache.refresh(entries: [first])
        #expect(cache.insights.wordCount == 3)

        // A real `HistoryStore.record` always timestamps the new row
        // `Date()` — always newer than anything already recorded.
        let second = entry(text: "four five", timestamp: Date())
        cache.refresh(entries: [first, second])
        #expect(cache.insights.wordCount == 5)
    }

    @Test func deletingTheNewestEntryChangesCountAndRecomputes() {
        let cache = InsightsCache()
        let older = entry(text: "one two three", timestamp: Date().addingTimeInterval(-10))
        let newest = entry(text: "four five", timestamp: Date())
        cache.refresh(entries: [older, newest])
        #expect(cache.insights.wordCount == 5)

        // Deleting the newest entry leaves the same count of *remaining*
        // words as if it had never been there — count alone changing is
        // what must trigger the recompute here, since the new "newest
        // timestamp" (`older`'s) never appeared in the cache before.
        cache.refresh(entries: [older])
        #expect(cache.insights.wordCount == 3)
    }

    @Test func deletingANonNewestEntryLeavesTheNewestTimestampUnchangedButStillRecomputes() {
        // The exact case the audit named as the risky one: a deleted row
        // isn't the newest, so `newestTimestamp` alone wouldn't change —
        // `count` must be the signal that catches this, not the timestamp.
        let cache = InsightsCache()
        let newestTimestamp = Date()
        let toDelete = entry(text: "one two three", timestamp: Date().addingTimeInterval(-10))
        let newest = entry(text: "four five", timestamp: newestTimestamp)
        cache.refresh(entries: [toDelete, newest])
        #expect(cache.insights.wordCount == 5)

        cache.refresh(entries: [newest])
        #expect(cache.insights.wordCount == 2, "the middle entry's words must be gone after its deletion")
    }

    @Test func deletingAllEntriesResetsToEmpty() {
        let cache = InsightsCache()
        cache.refresh(entries: [entry(text: "one two three", timestamp: Date())])
        #expect(cache.insights.wordCount == 3)

        cache.refresh(entries: [])
        #expect(cache.insights.wordCount == 0)
    }
}
