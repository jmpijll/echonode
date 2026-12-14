import Foundation
import SwiftData

/// One completed dictation, persisted for the searchable History tab.
/// `nonisolated` so the Library's stats can read rows from a background
/// `ModelContext` (`InsightsEngine`) without touching the main actor.
@Model
final nonisolated class DictationHistoryEntry {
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
    /// JSON-encoded `[TokenTiming]` (Settings → Dictation), for
    /// `rawText` specifically — `nil` for rows written before this field
    /// existed (additive SwiftData migration, matching `rawText`'s own
    /// precedent) and whenever the experimental confidence toggle was off
    /// for that dictation. Stored as opaque `Data` rather than a typed
    /// SwiftData relationship since it's a small, read-mostly diagnostic
    /// blob, not a queryable field in its own right.
    var confidenceData: Data?
    /// Name of this dictation's kept recording in `RecordingFiles`' directory
    /// ("Keep recordings for 7 days"); `nil` when none was kept, it expired, or
    /// the entry predates the feature. Additive with a `nil` default, like
    /// `rawText` and `confidenceData`, so existing stores migrate lightweight.
    var audioFileName: String?
    /// Set when the user chose "Undo cleanup" and the raw transcript replaced
    /// the polished text in the field; `text` then holds the raw transcript,
    /// so the stats count what actually stayed in the document.
    var cleanupUndone: Bool = false
    /// Stable identifier of the crash-recovery spool this entry came from, or
    /// `nil` for ordinary dictations. Prevents creating duplicate entries if
    /// the app crashes or fails to unlink the claimed spool after saving.
    /// Additive with a `nil` default so existing stores migrate lightweight.
    var recoveryID: String?

    init(
        text: String, rawText: String, timestamp: Date, targetAppBundleID: String?, duration: TimeInterval, engine: String,
        confidenceData: Data? = nil, recoveryID: String? = nil
    ) {
        self.text = text
        self.rawText = rawText
        self.timestamp = timestamp
        self.targetAppBundleID = targetAppBundleID
        self.duration = duration
        self.engine = engine
        self.confidenceData = confidenceData
        self.recoveryID = recoveryID
    }
}
