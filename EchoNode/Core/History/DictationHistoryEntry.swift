import Foundation
import SwiftData

/// One completed dictation, persisted for the searchable History tab.
@Model
final class DictationHistoryEntry {
    var text: String
    var timestamp: Date
    /// Bundle identifier of the app the text was inserted into, if known.
    var targetAppBundleID: String?
    var duration: TimeInterval
    /// `TranscriptionEngineKind.rawValue` of the engine that produced `text`.
    var engine: String

    init(text: String, timestamp: Date, targetAppBundleID: String?, duration: TimeInterval, engine: String) {
        self.text = text
        self.timestamp = timestamp
        self.targetAppBundleID = targetAppBundleID
        self.duration = duration
        self.engine = engine
    }
}
