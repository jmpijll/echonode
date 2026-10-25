import Foundation
import Observation
import SwiftData

/// The Library's headline stats, with what the Coach needs to decide whether
/// it is worth showing. Cheap to compute (no language detection).
nonisolated struct InsightsSnapshot: Sendable {
    let insights: HistoryInsights
    /// Real dictations in the coach's current window.
    let coachSampleCount: Int
    /// When the coach windows next change on their own (an entry aging across
    /// the 30-day boundary), or `nil` if they never will. The snapshot is
    /// stale from this instant even if history is untouched.
    let validUntil: Date?

    var coachHasEnoughData: Bool {
        coachSampleCount >= DictationCoachInsights.minimumSampleCount
    }
}

/// The Coach, with the instant it stops being true.
nonisolated struct CoachSnapshot: Sendable {
    let coach: DictationCoachInsights
    let validUntil: Date?
}

/// Runs the O(entries) passes off the main actor, over value copies of the
/// entries. Owns the per-entry language-detection cache: detection (a fresh
/// `NLLanguageRecognizer` per call) dominates the Coach's cost, and an entry's
/// language only changes if its text does, so each is recognized once.
actor InsightsEngine {
    private struct LanguageKey: Hashable {
        let id: PersistentIdentifier
        let textHash: Int
    }

    private let detect: @Sendable (String) -> EnhancementLanguage
    private let didStartWork: @Sendable () -> Void
    private var languages: [LanguageKey: EnhancementLanguage] = [:]

    /// - Parameter didStartWork: called as each computation begins, on the
    ///   engine's own executor; lets tests observe where the work really runs.
    init(
        detect: @escaping @Sendable (String) -> EnhancementLanguage = DictationCoachInsights.detectedLanguage,
        didStartWork: @escaping @Sendable () -> Void = {}
    ) {
        self.detect = detect
        self.didStartWork = didStartWork
    }

    func summary(of entries: [InsightsEntry], now: Date, displayNames: [String: String]) -> InsightsSnapshot {
        didStartWork()
        return InsightsSnapshot(
            insights: HistoryInsights.compute(from: entries, displayNames: displayNames),
            coachSampleCount: DictationCoachInsights.sampleCount(in: entries, now: now),
            validUntil: DictationCoachInsights.nextWindowChange(in: entries, after: now)
        )
    }

    func coach(of entries: [InsightsEntry], now: Date) -> CoachSnapshot {
        didStartWork()
        var seen: [LanguageKey: EnhancementLanguage] = [:]
        let coach = DictationCoachInsights.compute(from: entries, now: now) { entry in
            let key = LanguageKey(id: entry.id, textHash: entry.rawText.hashValue)
            let language = languages[key] ?? detect(entry.rawText)
            seen[key] = language
            return language
        }
        // Keep only what is still in history, so deleted entries don't pile up.
        languages = seen
        return CoachSnapshot(coach: coach, validUntil: DictationCoachInsights.nextWindowChange(in: entries, after: now))
    }
}

/// Owns the Library's stats across panes: the result outlives the view, so
/// switching panes never recomputes. The history list renders immediately and
/// the stats arrive when the background pass finishes; a stale result stays on
/// screen until its replacement lands.
///
/// A result is reused while history is unchanged and the clock hasn't passed
/// its `validUntil`. The key is `(count, newest timestamp)`, which covers
/// `HistoryStore`'s whole mutation surface: `record` stamps the new row with
/// the current time (newer than every existing row), every delete changes
/// `count`, and there is no in-place edit. Reading the newest timestamp is
/// O(1) because callers pass the `@Query`'s newest-first order.
@MainActor @Observable
final class InsightsStore {
    typealias Summarize = @Sendable ([InsightsEntry], Date, [String: String]) async -> InsightsSnapshot
    typealias ComputeCoach = @Sendable ([InsightsEntry], Date) async -> CoachSnapshot

    private struct Key: Equatable {
        let count: Int
        let newestTimestamp: Date?
    }

    private(set) var snapshot: InsightsSnapshot?
    private(set) var coach: DictationCoachInsights?

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let summarize: Summarize
    @ObservationIgnored private let computeCoach: ComputeCoach
    @ObservationIgnored private var snapshotKey: Key?
    @ObservationIgnored private var coachKey: Key?
    @ObservationIgnored private var coachValidUntil: Date?
    /// Bumped by every request, so a result that was overtaken by a newer
    /// request (history changed while it was computing) is dropped.
    @ObservationIgnored private var snapshotGeneration = 0
    @ObservationIgnored private var coachGeneration = 0

    init(
        now: @escaping () -> Date = Date.init,
        engine: InsightsEngine = InsightsEngine()
    ) {
        self.now = now
        summarize = { await engine.summary(of: $0, now: $1, displayNames: $2) }
        computeCoach = { await engine.coach(of: $0, now: $1) }
    }

    /// For tests: replaces the computation.
    init(now: @escaping () -> Date, summarize: @escaping Summarize, computeCoach: @escaping ComputeCoach) {
        self.now = now
        self.summarize = summarize
        self.computeCoach = computeCoach
    }

    /// Brings `snapshot` up to date with `entries` (newest first) unless it
    /// already is.
    func refresh(newestFirst entries: [DictationHistoryEntry]) async {
        let currentTime = now()
        let key = Key(count: entries.count, newestTimestamp: entries.first?.timestamp)
        if let snapshot, key == snapshotKey, isFresh(snapshot.validUntil, at: currentTime) {
            return
        }

        let values = entries.map(InsightsEntry.init)
        let displayNames = HistoryInsights.displayNames(for: values)
        snapshotGeneration += 1
        let generation = snapshotGeneration
        let result = await summarize(values, currentTime, displayNames)
        guard generation == snapshotGeneration else { return }
        snapshot = result
        snapshotKey = key
    }

    /// Computes the Coach for `entries` (newest first) unless it is already
    /// current. Only worth calling once the Coach is on screen: it runs
    /// language detection over every entry.
    func loadCoach(newestFirst entries: [DictationHistoryEntry]) async {
        let currentTime = now()
        let key = Key(count: entries.count, newestTimestamp: entries.first?.timestamp)
        if coach != nil, key == coachKey, isFresh(coachValidUntil, at: currentTime) {
            return
        }

        let values = entries.map(InsightsEntry.init)
        coachGeneration += 1
        let generation = coachGeneration
        let result = await computeCoach(values, currentTime)
        guard generation == coachGeneration else { return }
        coach = result.coach
        coachKey = key
        coachValidUntil = result.validUntil
    }

    private func isFresh(_ validUntil: Date?, at time: Date) -> Bool {
        validUntil.map { time < $0 } ?? true
    }
}
