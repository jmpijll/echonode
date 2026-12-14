import Foundation

/// Aggregates dictation history into the stats the Library's Insights strip shows:
/// words dictated, dictation time, estimated time saved vs. typing, and a
/// per-app breakdown. Deliberately reads only entries with a real recorded
/// audio duration (`duration > 0`) that aren't Meeting Notes exports
/// (`engine == "meeting"`) — that's live dictation and file transcription;
/// Command Mode and Transforms record `duration: 0`, and multi-speaker Meeting
/// Notes exports would skew personal dictation counts and time saved. This is
/// a deliberate scope call, not an oversight.
nonisolated struct HistoryInsights {
    struct AppBreakdown: Identifiable, Equatable {
        var id: String {
            bundleID ?? ""
        }

        let bundleID: String?
        let displayName: String
        let wordCount: Int
        let duration: TimeInterval
    }

    let wordCount: Int
    let dictationTime: TimeInterval
    let estimatedTimeSaved: TimeInterval
    let perApp: [AppBreakdown]

    /// A commonly cited average adult typing speed. Fixed, not a setting —
    /// this is meant to stay a simple read-only stats view over data that
    /// already exists, not a new configurable surface.
    static let assumedTypingWordsPerMinute: Double = 40

    /// `displayNames` maps a bundle ID to its app name; resolving names needs
    /// the main actor, so callers do that (for the few distinct IDs) up front.
    static func compute(from entries: [InsightsEntry], displayNames: [String: String]) -> HistoryInsights {
        let counted = entries.filter(\.countsTowardDictationInsights)
        let totalWordCount = counted.reduce(0) { $0 + wordCount(in: $1.text) }
        let dictationTime = counted.reduce(0) { $0 + $1.duration }
        let typingTime = (Double(totalWordCount) / assumedTypingWordsPerMinute) * 60
        let estimatedTimeSaved = max(0, typingTime - dictationTime)

        var buckets: [String: AppBreakdown] = [:]
        for entry in counted {
            let key = entry.bundleID ?? ""
            let existing = buckets[key]
            let name = existing?.displayName
                ?? entry.bundleID.map { displayNames[$0] ?? $0 }
                ?? String(localized: "No app")
            buckets[key] = AppBreakdown(
                bundleID: entry.bundleID,
                displayName: name,
                wordCount: (existing?.wordCount ?? 0) + wordCount(in: entry.text),
                duration: (existing?.duration ?? 0) + entry.duration
            )
        }
        let perApp = buckets.values.sorted { $0.duration > $1.duration }

        return HistoryInsights(
            wordCount: totalWordCount, dictationTime: dictationTime, estimatedTimeSaved: estimatedTimeSaved, perApp: perApp
        )
    }

    #if DEBUG
        /// Convenience for tests, which still hold `DictationHistoryEntry`
        /// models. Production reads `InsightsEntry` values off the main actor
        /// (see `InsightsStore`), so this overload does not ship in Release.
        @MainActor
        static func compute(from entries: [DictationHistoryEntry]) -> HistoryInsights {
            let values = entries.map(InsightsEntry.init)
            return compute(from: values, displayNames: displayNames(for: values))
        }
    #endif

    /// App names for every distinct bundle ID in `entries`.
    static func displayNames(for entries: [InsightsEntry]) -> [String: String] {
        Set(entries.compactMap(\.bundleID)).reduce(into: [:]) {
            $0[$1] = InstalledApplicationDirectory.displayName(forBundleID: $1)
        }
    }

    private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
