import Foundation

/// Aggregates dictation history into the stats the Library's Insights strip shows:
/// words dictated, dictation time, estimated time saved vs. typing, and a
/// per-app breakdown. Deliberately reads only entries with a real recorded
/// audio duration (`duration > 0`) — that's exactly live dictation and file
/// transcription (M17); Command Mode and Transforms (M16) both record
/// `duration: 0` today, since neither captures a trackable audio session, so
/// they're excluded rather than silently counted as free words. This was a
/// deliberate scope call, not an oversight — see `docs/HANDOFF.md`'s "Built
/// in M18" section before changing which entries count.
struct HistoryInsights {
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

    @MainActor
    static func compute(from entries: [DictationHistoryEntry]) -> HistoryInsights {
        let counted = entries.filter { $0.duration > 0 }
        let totalWordCount = counted.reduce(0) { $0 + wordCount(in: $1.text) }
        let dictationTime = counted.reduce(0) { $0 + $1.duration }
        let typingTime = (Double(totalWordCount) / assumedTypingWordsPerMinute) * 60
        let estimatedTimeSaved = max(0, typingTime - dictationTime)

        var buckets: [String: AppBreakdown] = [:]
        for entry in counted {
            let key = entry.targetAppBundleID ?? ""
            let existing = buckets[key]
            let name = existing?.displayName
                ?? entry.targetAppBundleID.map(InstalledApplicationDirectory.displayName(forBundleID:))
                ?? String(localized: "No app")
            buckets[key] = AppBreakdown(
                bundleID: entry.targetAppBundleID,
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

    private static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
