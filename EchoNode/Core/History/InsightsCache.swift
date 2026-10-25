import Foundation

/// Everything the Library's Insights strip and Coach read for one render,
/// computed together so a single `InsightsCache.snapshot` serves the whole
/// view body.
struct InsightsSnapshot {
    let insights: HistoryInsights
    let coach: DictationCoachInsights
    /// When the coach's rolling windows next change on their own (an entry
    /// aging across the 30-day boundary), or `nil` if they never will. The
    /// snapshot is stale from this instant even if history is untouched.
    let validUntil: Date?

    @MainActor
    static func compute(from entries: [DictationHistoryEntry], now: Date) -> InsightsSnapshot {
        InsightsSnapshot(
            insights: HistoryInsights.compute(from: entries),
            coach: DictationCoachInsights.compute(from: entries, now: now),
            validUntil: DictationCoachInsights.nextWindowChange(in: entries, after: now)
        )
    }
}

/// Memoizes `InsightsSnapshot` across SwiftUI renders. Both stats are
/// O(entries) passes (regex counting over every raw transcript), so a render
/// that did not change history, and did not cross a coach window boundary,
/// must not repeat them.
///
/// A plain, non-`@Observable` class stored in `@State`: mutating it during
/// `body` evaluation must not itself trigger a render. `@Query` is what
/// re-runs `body` when history changes; this only decides whether the
/// expensive part is worth redoing once `body` is already running.
///
/// The cache key is `(count, newest timestamp)`, which covers
/// `HistoryStore`'s whole mutation surface: `record` stamps the new row with
/// the current time (newer than every existing row), every delete changes
/// `count`, and there is no in-place edit. Reading the newest timestamp is
/// O(1) because callers pass the `@Query`'s newest-first order.
@MainActor
final class InsightsCache {
    private struct Key: Equatable {
        let count: Int
        let newestTimestamp: Date?
    }

    private let now: () -> Date
    private let compute: @MainActor ([DictationHistoryEntry], Date) -> InsightsSnapshot
    private var key: Key?
    private var cached: InsightsSnapshot?

    init(
        now: @escaping () -> Date = Date.init,
        compute: @escaping @MainActor ([DictationHistoryEntry], Date) -> InsightsSnapshot = InsightsSnapshot.compute(from:now:)
    ) {
        self.now = now
        self.compute = compute
    }

    /// The snapshot for `entries` (newest first), recomputed only when
    /// history changed or the clock passed the cached snapshot's `validUntil`.
    func snapshot(newestFirst entries: [DictationHistoryEntry]) -> InsightsSnapshot {
        let currentTime = now()
        let newKey = Key(count: entries.count, newestTimestamp: entries.first?.timestamp)
        if let cached, newKey == key, cached.validUntil.map({ currentTime < $0 }) ?? true {
            return cached
        }
        let fresh = compute(entries, currentTime)
        key = newKey
        cached = fresh
        return fresh
    }
}
