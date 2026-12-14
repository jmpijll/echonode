import Foundation
import SwiftData

/// The few fields of a `DictationHistoryEntry` the stats read, copied out as
/// an immutable value so the O(entries) passes can run off the main actor —
/// SwiftData models are main-actor bound and must not cross isolation.
nonisolated struct InsightsEntry: Sendable {
    static let meetingEngine = "meeting"

    let id: PersistentIdentifier
    let timestamp: Date
    let text: String
    let rawText: String
    let duration: TimeInterval
    let bundleID: String?
    let engine: String

    /// Real dictation and file-transcription entries have `duration > 0` and
    /// aren't multi-speaker Meeting Notes exports (`engine == "meeting"`),
    /// which would skew dictation word counts, time saved, and Coach rates.
    var countsTowardDictationInsights: Bool {
        duration > 0 && engine != Self.meetingEngine
    }

    init(_ entry: DictationHistoryEntry) {
        id = entry.persistentModelID
        timestamp = entry.timestamp
        text = entry.text
        rawText = entry.rawText
        duration = entry.duration
        bundleID = entry.targetAppBundleID
        engine = entry.engine
    }
}
