import Foundation

/// M55 "Dictation Coach": local-only speaking-trend insights layered on top
/// of M18's `HistoryInsights` — filler-word rate, self-correction rate,
/// pace, and the words you correct most often, each (except the word list)
/// compared against the prior equal-length window so a change means
/// something ("your filler-word rate dropped 12% from the 30 days
/// before"). Gauntlet-irrelevant (per `ROADMAP.md`'s own M55 entry): pure
/// stats over history already on disk, no ASR/model quality question to
/// validate — the usual unit-test + live-verification bar applies instead,
/// same as `HistoryInsights` itself.
///
/// Reuses `rawText` (the pre-cleanup, pre-polish ASR output already stored
/// per `DictationHistoryEntry`) rather than the final `text` — filler
/// words and self-corrections only exist in what was actually said, not in
/// what the cleanup pipeline already removed.
nonisolated struct DictationCoachInsights {
    /// A rate compared against the prior equal-length window. `previous`
    /// is `nil` when there's no data at all in that window yet (a new
    /// user, or one who only recently started dictating) — the UI shows
    /// "not enough history yet" rather than a misleading 0% or ±∞ change.
    struct Trend: Equatable {
        let current: Double
        let previous: Double?

        /// Percent change from `previous` to `current`. `nil` when
        /// `previous` is `nil` or zero — a percent change *from* zero is
        /// undefined, not "infinite%."
        var percentChange: Double? {
            guard let previous, previous > 0 else { return nil }
            return ((current - previous) / previous) * 100
        }
    }

    struct CorrectedWord: Identifiable, Equatable {
        var id: String {
            word
        }

        let word: String
        let count: Int
    }

    /// Filler words per 100 words spoken (raw, pre-cleanup) — a rate, not
    /// a raw count, so periods with different amounts of dictation stay
    /// comparable.
    let fillerWordRate: Trend
    /// Self-corrections ("no wait, I mean…") per 100 words.
    let selfCorrectionRate: Trend
    /// Words per minute of actual recording time.
    let pace: Trend
    /// The words most often said right before a self-correction cue,
    /// across all of history, not just the current window — a top-N list
    /// needs more data than a 30-day rate to be meaningful. See
    /// `SelfCorrectionResolver.correctedWords`'s doc comment for this
    /// heuristic's real, documented limitation.
    let topCorrectedWords: [CorrectedWord]
    /// How many real dictations fall inside the current window; the stats
    /// above only mean something with a handful of samples behind them.
    let sampleCount: Int

    /// Fewer dictations than this in the current window and the trends are
    /// noise, so the Library hides the Coach instead of showing them.
    static let minimumSampleCount = 20

    var hasEnoughData: Bool {
        sampleCount >= Self.minimumSampleCount
    }

    /// Rolling, not calendar-aligned — "the last 30 days" vs. "the 30
    /// days before that," so both windows always have an equal, fair word
    /// count to compare rather than inheriting a calendar month's uneven
    /// length.
    static let windowLength: TimeInterval = 30 * 24 * 60 * 60

    /// How many of `topCorrectedWords` to keep — enough to feel like a
    /// real pattern, short enough to stay a glance, not a report.
    private static let topCorrectedWordsLimit = 5

    /// An entry the coach counts, with its detected language.
    private struct Counted {
        let entry: InsightsEntry
        let language: EnhancementLanguage
    }

    /// Windows are half-open, `(start, end]`: an entry exactly `windowLength`
    /// old has left the current window and is in the previous one, and one
    /// exactly `2 * windowLength` old is out of both. `nextWindowChange`
    /// reports the instants these memberships flip, so membership and expiry
    /// must stay one definition.
    private static func isCurrent(_ entry: InsightsEntry, now: Date) -> Bool {
        entry.timestamp > now.addingTimeInterval(-windowLength)
    }

    private static func isPrevious(_ entry: InsightsEntry, now: Date) -> Bool {
        !isCurrent(entry, now: now) && entry.timestamp > now.addingTimeInterval(-2 * windowLength)
    }

    /// Same real-dictation filter `HistoryInsights` uses, plus `rawText`
    /// non-empty — a Command Mode/Transform entry (duration 0) or a row from
    /// before `rawText` existed contributes nothing meaningful to any stat.
    private static func isCounted(_ entry: InsightsEntry) -> Bool {
        entry.duration > 0 && !entry.rawText.isEmpty
    }

    /// How many real dictations fall in the current window: a cheap pass (no
    /// language detection) that decides whether the Coach is worth showing.
    static func sampleCount(in entries: [InsightsEntry], now: Date) -> Int {
        entries.reduce(0) { $0 + (isCounted($1) && isCurrent($1, now: now) ? 1 : 0) }
    }

    /// The earliest instant after `now` at which an entry crosses a window
    /// boundary (current → previous, or previous → out of range), i.e. when
    /// a result computed at `now` stops being true even though history did
    /// not change. `nil` when no entry will ever cross one again.
    static func nextWindowChange(in entries: [InsightsEntry], after now: Date) -> Date? {
        entries
            .filter(isCounted)
            .flatMap { [$0.timestamp.addingTimeInterval(windowLength), $0.timestamp.addingTimeInterval(2 * windowLength)] }
            .filter { $0 > now }
            .min()
    }

    /// `language` is asked once per counted entry — it is the expensive part
    /// (a fresh `NLLanguageRecognizer` per call), so a caller that computes
    /// repeatedly passes a caching one.
    static func compute(
        from entries: [InsightsEntry], now: Date, language: (InsightsEntry) -> EnhancementLanguage
    ) -> DictationCoachInsights {
        let counted = entries.filter(isCounted).map { Counted(entry: $0, language: language($0)) }
        let current = counted.filter { isCurrent($0.entry, now: now) }
        let previous = counted.filter { isPrevious($0.entry, now: now) }

        return DictationCoachInsights(
            fillerWordRate: rate(current: current, previous: previous, metric: fillerWordCount),
            selfCorrectionRate: rate(current: current, previous: previous, metric: selfCorrectionCount),
            pace: Trend(current: wordsPerMinute(current), previous: previous.isEmpty ? nil : wordsPerMinute(previous)),
            topCorrectedWords: correctedWordCounts(in: counted),
            sampleCount: current.count
        )
    }

    @MainActor
    static func compute(from entries: [DictationHistoryEntry], now: Date = Date()) -> DictationCoachInsights {
        compute(from: entries.map(InsightsEntry.init), now: now) { detectedLanguage($0.rawText) }
    }

    @MainActor
    static func nextWindowChange(in entries: [DictationHistoryEntry], after now: Date) -> Date? {
        nextWindowChange(in: entries.map(InsightsEntry.init), after: now)
    }

    private static func rate(current: [Counted], previous: [Counted], metric: (Counted) -> Int) -> Trend {
        Trend(
            current: perHundredWords(current, metric: metric),
            previous: previous.isEmpty ? nil : perHundredWords(previous, metric: metric)
        )
    }

    private static func perHundredWords(_ entries: [Counted], metric: (Counted) -> Int) -> Double {
        let totalWords = entries.reduce(0) { $0 + wordCount(in: $1.entry.rawText) }
        guard totalWords > 0 else { return 0 }
        return Double(entries.reduce(0) { $0 + metric($1) }) / Double(totalWords) * 100
    }

    private static func wordsPerMinute(_ entries: [Counted]) -> Double {
        let totalDuration = entries.reduce(0) { $0 + $1.entry.duration }
        guard totalDuration > 0 else { return 0 }
        let totalWords = entries.reduce(0) { $0 + wordCount(in: $1.entry.rawText) }
        return Double(totalWords) / (totalDuration / 60)
    }

    private static func fillerWordCount(_ counted: Counted) -> Int {
        FillerWordRemover.count(in: counted.entry.rawText, language: counted.language)
    }

    private static func selfCorrectionCount(_ counted: Counted) -> Int {
        SelfCorrectionResolver.correctedWords(in: counted.entry.rawText, language: counted.language).count
    }

    private static func correctedWordCounts(in entries: [Counted]) -> [CorrectedWord] {
        var counts: [String: Int] = [:]
        for counted in entries {
            for word in SelfCorrectionResolver.correctedWords(in: counted.entry.rawText, language: counted.language) {
                counts[word, default: 0] += 1
            }
        }
        return counts
            .map { CorrectedWord(word: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
            .prefix(topCorrectedWordsLimit)
            .map(\.self)
    }

    /// `DictationHistoryEntry` doesn't store which language a dictation
    /// was in, so this falls back to the same free, engine-agnostic
    /// detector `DictationOutcomeBuilder.withDetectedLanguage` already
    /// uses — `.unknown` (its own no-signal case) rather than guessing when
    /// detection isn't confident.
    static func detectedLanguage(_ text: String) -> EnhancementLanguage {
        EnhancementLanguage.resolve(selected: .auto, detectedCode: TranscriptLanguageDetector.detect(text))
    }

    private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
