import Foundation
import SwiftData

/// The few fields of a `DictationHistoryEntry` the stats read, copied out as
/// an immutable value so the O(entries) passes can run off the main actor —
/// SwiftData models are main-actor bound and must not cross isolation.
nonisolated struct InsightsEntry: Sendable {
    let id: PersistentIdentifier
    let timestamp: Date
    let text: String
    let rawText: String
    let duration: TimeInterval
    let bundleID: String?

    @MainActor
    init(_ entry: DictationHistoryEntry) {
        id = entry.persistentModelID
        timestamp = entry.timestamp
        text = entry.text
        rawText = entry.rawText
        duration = entry.duration
        bundleID = entry.targetAppBundleID
    }
}
