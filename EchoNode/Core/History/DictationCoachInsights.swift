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
struct DictationCoachInsights {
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

    @MainActor
    static func compute(from entries: [DictationHistoryEntry], now: Date = Date()) -> DictationCoachInsights {
        // Same real-dictation filter `HistoryInsights` uses, plus
        // `rawText` non-empty — a Command Mode/Transform entry (duration
        // 0) or a row from before `rawText` existed contributes nothing
        // meaningful to any of these stats.
        let counted = entries.filter { $0.duration > 0 && !$0.rawText.isEmpty }
        let currentWindowStart = now.addingTimeInterval(-windowLength)
        let previousWindowStart = now.addingTimeInterval(-2 * windowLength)
        let currentEntries = counted.filter { $0.timestamp >= currentWindowStart }
        let previousEntries = counted.filter { $0.timestamp >= previousWindowStart && $0.timestamp < currentWindowStart }

        // Detected once per entry, not once per stat: `detectedLanguage`
        // builds a fresh `NLLanguageRecognizer` per call, and every entry in
        // `counted` would otherwise be re-detected up to three times (filler
        // rate, self-correction rate, and the all-time corrected-words list).
        let languages = Dictionary(uniqueKeysWithValues: counted.map { (ObjectIdentifier($0), detectedLanguage($0.rawText)) })

        return DictationCoachInsights(
            fillerWordRate: rate(current: currentEntries, previous: previousEntries, languages: languages, metric: fillerWordCount),
            selfCorrectionRate: rate(
                current: currentEntries, previous: previousEntries, languages: languages, metric: selfCorrectionCount
            ),
            pace: Trend(
                current: wordsPerMinute(currentEntries),
                previous: previousEntries.isEmpty ? nil : wordsPerMinute(previousEntries)
            ),
            topCorrectedWords: correctedWordCounts(in: counted, languages: languages),
            sampleCount: currentEntries.count
        )
    }

    /// The earliest instant after `now` at which an entry crosses a window
    /// boundary (current → previous, or previous → out of range), i.e. when
    /// a result computed at `now` stops being true even though history did
    /// not change. `nil` when no entry will ever cross one again.
    @MainActor
    static func nextWindowChange(in entries: [DictationHistoryEntry], after now: Date) -> Date? {
        entries
            .filter { $0.duration > 0 && !$0.rawText.isEmpty }
            .flatMap { [$0.timestamp.addingTimeInterval(windowLength), $0.timestamp.addingTimeInterval(2 * windowLength)] }
            .filter { $0 > now }
            .min()
    }

    private static func rate(
        current: [DictationHistoryEntry], previous: [DictationHistoryEntry], languages: [ObjectIdentifier: EnhancementLanguage],
        metric: (DictationHistoryEntry, EnhancementLanguage) -> Int
    ) -> Trend {
        Trend(
            current: perHundredWords(current, languages: languages, metric: metric),
            previous: previous.isEmpty ? nil : perHundredWords(previous, languages: languages, metric: metric)
        )
    }

    private static func perHundredWords(
        _ entries: [DictationHistoryEntry], languages: [ObjectIdentifier: EnhancementLanguage],
        metric: (DictationHistoryEntry, EnhancementLanguage) -> Int
    ) -> Double {
        let totalWords = entries.reduce(0) { $0 + wordCount(in: $1.rawText) }
        guard totalWords > 0 else { return 0 }
        let totalMetric = entries.reduce(0) { $0 + metric($1, languages[ObjectIdentifier($1)] ?? .unknown) }
        return Double(totalMetric) / Double(totalWords) * 100
    }

    private static func wordsPerMinute(_ entries: [DictationHistoryEntry]) -> Double {
        let totalDuration = entries.reduce(0) { $0 + $1.duration }
        guard totalDuration > 0 else { return 0 }
        let totalWords = entries.reduce(0) { $0 + wordCount(in: $1.rawText) }
        return Double(totalWords) / (totalDuration / 60)
    }

    private static func fillerWordCount(_ entry: DictationHistoryEntry, language: EnhancementLanguage) -> Int {
        FillerWordRemover.count(in: entry.rawText, language: language)
    }

    private static func selfCorrectionCount(_ entry: DictationHistoryEntry, language: EnhancementLanguage) -> Int {
        SelfCorrectionResolver.correctedWords(in: entry.rawText, language: language).count
    }

    private static func correctedWordCounts(
        in entries: [DictationHistoryEntry], languages: [ObjectIdentifier: EnhancementLanguage]
    ) -> [CorrectedWord] {
        var counts: [String: Int] = [:]
        for entry in entries {
            let language = languages[ObjectIdentifier(entry)] ?? .unknown
            for word in SelfCorrectionResolver.correctedWords(in: entry.rawText, language: language) {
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
    /// uses (M36) — real-verified there against real English/Dutch
    /// transcripts including short, disfluent ones (`docs/RESEARCH.md`'s
    /// M33 entry). `.unknown` (its own no-signal case) rather than
    /// guessing when detection isn't confident.
    private static func detectedLanguage(_ text: String) -> EnhancementLanguage {
        EnhancementLanguage.resolve(selected: .auto, detectedCode: TranscriptLanguageDetector.detect(text))
    }

    private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
