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
/// `HistoryStore`'s whole mutation surface — `record` stamps the new row with
/// the current time (newer than every existing row), every delete changes the
/// count, and there is no in-place edit. Cheap to read from the `@Query`
/// (newest first), which is why the view hands over a key, not the entries.
nonisolated struct HistoryKey: Hashable, Sendable {
    let count: Int
    let newestTimestamp: Date?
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
/// A result is reused while history is unchanged and the clock hasn't passed
/// its `validUntil`. While the Library is open (`setObserving`), the store
/// also wakes itself at the earliest `validUntil` and recomputes, so numbers
/// don't go stale under a view that stays open. Every request advances a
/// generation *before* its cache check, so whatever was in flight when a newer
/// request arrived — cache hit or not — is dropped on completion.
@MainActor @Observable
final class InsightsStore {
    typealias Summarize = @Sendable (HistoryKey, Date) async -> InsightsSnapshot
    typealias ComputeCoach = @Sendable (HistoryKey, Date) async -> CoachSnapshot
    /// Sleeps for the given number of seconds; throws if cancelled.
    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private(set) var snapshot: InsightsSnapshot?
    private(set) var coach: DictationCoachInsights?

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let summarize: Summarize
    @ObservationIgnored private let computeCoach: ComputeCoach
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private var snapshotKey: HistoryKey?
    @ObservationIgnored private var coachKey: HistoryKey?
    @ObservationIgnored private var coachValidUntil: Date?
    @ObservationIgnored private var latestKey: HistoryKey?
    @ObservationIgnored private var isObserving = false
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var summaryGeneration = 0
    @ObservationIgnored private var coachGeneration = 0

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

    /// The Library is on screen: keep the stats current as time passes.
    func setObserving(_ observing: Bool) {
        isObserving = observing
        if observing {
            scheduleWake()
        } else {
            wakeTask?.cancel()
            wakeTask = nil
        }
    }

    /// Brings `snapshot` up to date with the history at `key` unless it
    /// already is.
    func refresh(for key: HistoryKey) async {
        latestKey = key
        // Before the cache check, so a hit also supersedes anything in flight
        // (an older request must never overwrite what the user is looking at).
        summaryGeneration += 1
        coachGeneration += 1
        let generation = summaryGeneration
        let currentTime = now()
        if let snapshot, key == snapshotKey, isFresh(snapshot.validUntil, at: currentTime) {
            return
        }

        let result = await summarize(key, currentTime)
        guard generation == summaryGeneration else { return }
        snapshot = result
        snapshotKey = key
        scheduleWake()
    }

    /// Computes the Coach for the history at `key` unless it is already
    /// current. Only worth calling once the Coach is on screen: it runs
    /// language detection over every entry.
    func loadCoach(for key: HistoryKey) async {
        latestKey = key
        coachGeneration += 1
        let generation = coachGeneration
        let currentTime = now()
        if coach != nil, key == coachKey, isFresh(coachValidUntil, at: currentTime) {
            return
        }

        let result = await computeCoach(key, currentTime)
        guard generation == coachGeneration else { return }
        coach = result.coach
        coachKey = key
        coachValidUntil = result.validUntil
        scheduleWake()
    }

    private func isFresh(_ validUntil: Date?, at time: Date) -> Bool {
        validUntil.map { time < $0 } ?? true
    }

    /// Arms one wake-up at the earliest instant a published result expires.
    /// Re-armed after every publish, so a result that expired while it was
    /// being computed is replaced straight away rather than kept as current.
    private func scheduleWake() {
        wakeTask?.cancel()
        wakeTask = nil
        guard isObserving else { return }
        let expiries = [snapshot?.validUntil, coach == nil ? nil : coachValidUntil].compactMap(\.self)
        guard let expiry = expiries.min() else { return }
        wakeTask = Task { [weak self, now, sleep] in
            let delay = expiry.timeIntervalSince(now())
            if delay > 0 {
                guard await (try? sleep(delay)) != nil else { return }
            }
            guard !Task.isCancelled else { return }
            await self?.wake()
        }
    }

    /// Recomputes whatever has expired for the latest key; the coach only if
    /// it was ever loaded (it is expensive and may not be on screen).
    private func wake() async {
        guard let key = latestKey else { return }
        await refresh(for: key)
        // Publishing re-armed the wake-up, which replaced (cancelled) this
        // one; the replacement now owns the rest, so don't compute twice.
        guard !Task.isCancelled else { return }
        if coach != nil {
            await loadCoach(for: key)
        }
    }
}
