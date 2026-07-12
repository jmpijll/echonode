import Foundation
import SwiftData

/// One completed dictation, persisted for the searchable History tab.
@Model
final class DictationHistoryEntry {
    var text: String
    /// The transcript before cleanup/polish — for dictation, the raw ASR
    /// output; for Command Mode, the transcribed instruction. Defaults to
    /// `""` for rows written before this field existed (additive SwiftData
    /// migration) and for entries where no raw text was ever different.
    var rawText: String = ""
    var timestamp: Date
    /// Bundle identifier of the app the text was inserted into, if known.
    var targetAppBundleID: String?
    var duration: TimeInterval
    /// `TranscriptionEngineKind.rawValue` of the engine that produced `text`.
    var engine: String

    init(text: String, rawText: String, timestamp: Date, targetAppBundleID: String?, duration: TimeInterval, engine: String) {
        self.text = text
        self.rawText = rawText
        self.timestamp = timestamp
        self.targetAppBundleID = targetAppBundleID
        self.duration = duration
        self.engine = engine
    }
}
