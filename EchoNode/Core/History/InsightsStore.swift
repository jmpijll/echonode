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

/// Identifies one state of the history: `(count, newest timestamp)` covers
/// `HistoryStore`'s mutation surface except one — `record` stamps the new row
/// with the current time (newer than every existing row) and every delete
/// changes the count, while `replaceText` and undoing a cleanup edit a row in
/// place, which `edits` counts. Cheap to read from the `@Query`
/// (newest first), which is why the view hands over a key, not the entries.
nonisolated struct HistoryKey: Hashable, Sendable {
    let count: Int
    let newestTimestamp: Date?
    /// Counts in-place text replacements (`HistoryStore.replaceText`), which
    /// change neither of the other two.
    var edits = 0
}

/// Runs the O(entries) passes off the main actor. It reads history itself
/// through its own `ModelContext` (a fresh one per load, so no model objects
/// stay resident and nothing is shared with the main context), copying rows
/// into `InsightsEntry` values — the main actor never touches the entries.
///
/// Also owns the per-entry language-detection cache: detection (a fresh
/// `NLLanguageRecognizer` per call) dominates the Coach's cost, and an entry's
/// language only changes if its text does, so each is recognized once.
actor InsightsEngine {
    private struct LanguageKey: Hashable {
        let id: PersistentIdentifier
        let textHash: Int
    }

    private let container: ModelContainer
    private let detect: @Sendable (String) -> EnhancementLanguage
    private let didStartWork: @Sendable () -> Void
    private var languages: [LanguageKey: EnhancementLanguage] = [:]
    private var loaded: (key: HistoryKey, entries: [InsightsEntry])?

    /// - Parameter didStartWork: called as each computation begins, on the
    ///   engine's own executor; lets tests observe where the work really runs.
    init(
        container: ModelContainer,
        detect: @escaping @Sendable (String) -> EnhancementLanguage = DictationCoachInsights.detectedLanguage,
        didStartWork: @escaping @Sendable () -> Void = {}
    ) {
        self.container = container
        self.detect = detect
        self.didStartWork = didStartWork
    }

    func summary(for key: HistoryKey, now: Date) -> InsightsSnapshot {
        didStartWork()
        let entries = entries(for: key)
        return InsightsSnapshot(
            insights: HistoryInsights.compute(from: entries, displayNames: HistoryInsights.displayNames(for: entries)),
            coachSampleCount: DictationCoachInsights.sampleCount(in: entries, now: now),
            validUntil: DictationCoachInsights.nextWindowChange(in: entries, after: now)
        )
    }

    func coach(for key: HistoryKey, now: Date) -> CoachSnapshot {
        didStartWork()
        let entries = entries(for: key)
        var seen: [LanguageKey: EnhancementLanguage] = [:]
        let coach = DictationCoachInsights.compute(from: entries, now: now) { entry in
            let languageKey = LanguageKey(id: entry.id, textHash: entry.rawText.hashValue)
            let language = languages[languageKey] ?? detect(entry.rawText)
            seen[languageKey] = language
            return language
        }
        // Keep only what is still in history, so deleted entries don't pile up.
        languages = seen
        return CoachSnapshot(coach: coach, validUntil: DictationCoachInsights.nextWindowChange(in: entries, after: now))
    }

    /// The history as of `key`, newest first; re-read only when the key moved.
    private func entries(for key: HistoryKey) -> [InsightsEntry] {
        if let loaded, loaded.key == key {
            return loaded.entries
        }
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<DictationHistoryEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        let entries = ((try? context.fetch(descriptor)) ?? []).map(InsightsEntry.init)
        loaded = (key, entries)
        return entries
    }
}

/// Owns the Library's stats across panes: the result outlives the view, so
/// switching panes never recomputes. The history list renders immediately and
/// the stats arrive when the background pass finishes; a stale result stays on
/// screen until its replacement lands.
///
/// All the work is one task. Any trigger (the history changed, the Coach was
/// expanded or collapsed, the pane appeared) cancels it and starts a new one,
/// so nothing older can land after something newer:
///
/// 1. compute the summary for the current history and publish it,
/// 2. if the Coach is demanded, compute it and publish it,
/// 3. sleep until the earliest `validUntil` (the next time an entry crosses a
///    coach window boundary) on the injected clock,
/// 4. start over.
///
/// A cancelled run never publishes. Results for the same history key that are
/// still valid are reused instead of recomputed, which makes a restart cheap.
/// The loop only runs while the Library is on screen (`stop()` ends it), holds
/// the store weakly while waiting, and is cancelled when the store goes away.
@MainActor @Observable
final class InsightsStore {
    typealias Summarize = @Sendable (HistoryKey, Date) async -> InsightsSnapshot
    typealias ComputeCoach = @Sendable (HistoryKey, Date) async -> CoachSnapshot
    /// Sleeps for the given number of seconds; throws if cancelled.
    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private(set) var snapshot: InsightsSnapshot?
    private(set) var coach: DictationCoachInsights?
    /// Set by the view while the Coach is expanded.
    private(set) var coachDemanded = false

    /// The Coach is wanted but has not been computed yet.
    var isLoadingCoach: Bool {
        coachDemanded && coach == nil
    }

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let summarize: Summarize
    @ObservationIgnored private let computeCoach: ComputeCoach
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private var historyKey: HistoryKey?
    @ObservationIgnored private var snapshotKey: HistoryKey?
    @ObservationIgnored private var coachKey: HistoryKey?
    @ObservationIgnored private var coachValidUntil: Date?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(
        container: ModelContainer,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) }
    ) {
        let engine = InsightsEngine(container: container)
        self.now = now
        self.sleep = sleep
        summarize = { await engine.summary(for: $0, now: $1) }
        computeCoach = { await engine.coach(for: $0, now: $1) }
    }

    /// For tests: replaces the computation.
    init(
        now: @escaping () -> Date, sleep: @escaping Sleep, summarize: @escaping Summarize, computeCoach: @escaping ComputeCoach
    ) {
        self.now = now
        self.sleep = sleep
        self.summarize = summarize
        self.computeCoach = computeCoach
    }

    isolated deinit {
        work?.cancel()
    }

    /// The history is at `historyKey` and the Coach is (not) on screen: bring
    /// the stats up to date, and keep them up to date until `stop()`.
    func update(historyKey: HistoryKey, coachDemanded: Bool) {
        self.historyKey = historyKey
        self.coachDemanded = coachDemanded
        restart()
    }

    /// The Library left the screen: stop computing and waiting.
    func stop() {
        work?.cancel()
        work = nil
    }

    /// Awaits the current run, which ends on its own only once nothing is left
    /// to expire. For tests.
    func waitForWork() async {
        await work?.value
    }

    private func restart() {
        work?.cancel()
        let (now, summarize, computeCoach, sleep) = (now, summarize, computeCoach, sleep)
        work = Task { [weak self] in
            while !Task.isCancelled {
                guard let input = self?.nextInput(at: now()) else { return }

                let summary: InsightsSnapshot
                if let cached = input.cachedSnapshot {
                    summary = cached
                } else {
                    summary = await summarize(input.key, input.time)
                    guard !Task.isCancelled, let store = self else { return }
                    store.snapshot = summary
                    store.snapshotKey = input.key
                }
                var expiries = [summary.validUntil]

                if input.coachDemanded {
                    if let cached = input.cachedCoach {
                        expiries.append(cached.validUntil)
                    } else {
                        let result = await computeCoach(input.key, input.time)
                        guard !Task.isCancelled, let store = self else { return }
                        store.coach = result.coach
                        store.coachKey = input.key
                        store.coachValidUntil = result.validUntil
                        expiries.append(result.validUntil)
                    }
                }

                guard let expiry = expiries.compactMap(\.self).min() else { return }
                let delay = expiry.timeIntervalSince(now())
                if delay > 0, await (try? sleep(delay)) == nil {
                    return
                }
            }
        }
    }

    /// What one pass of the loop works on, with whatever is still valid from
    /// an earlier pass.
    private struct Input {
        let key: HistoryKey
        let time: Date
        let coachDemanded: Bool
        let cachedSnapshot: InsightsSnapshot?
        let cachedCoach: CoachSnapshot?
    }

    private func nextInput(at time: Date) -> Input? {
        guard let key = historyKey else { return nil }
        let cachedSnapshot = snapshot.flatMap { snapshotKey == key && isFresh($0.validUntil, at: time) ? $0 : nil }
        let cachedCoach = coach.flatMap { coach in
            coachKey == key && isFresh(coachValidUntil, at: time) ? CoachSnapshot(coach: coach, validUntil: coachValidUntil) : nil
        }
        return Input(
            key: key, time: time, coachDemanded: coachDemanded, cachedSnapshot: cachedSnapshot, cachedCoach: cachedCoach
        )
    }

    private func isFresh(_ validUntil: Date?, at time: Date) -> Bool {
        validUntil.map { time < $0 } ?? true
    }
}
