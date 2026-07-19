import FluidAudio
import Foundation
import SwiftData

/// Thin wrapper around a `ModelContext` for recording and managing dictation
/// history — keeps SwiftData specifics out of `DictationCoordinator` and
/// gives tests an in-memory container to exercise against.
@MainActor final class HistoryStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// `engine` is a plain string, not `TranscriptionEngineKind` — most
    /// callers pass `someEngine.rawValue`, but a Transform (M16) has no ASR
    /// engine at all and passes its own marker instead. `HistorySettingsTab`
    /// already only renders an engine badge when the stored value happens to
    /// match a real `TranscriptionEngineKind` case, so an unrecognized
    /// marker like that one simply shows no badge, which is the correct,
    /// honest result rather than a fake engine name.
    /// `tokenTimings` (M34, Settings → Experimental) is `nil` for any caller
    /// that doesn't have per-word confidence data — most call sites, since
    /// the feature is opt-in — and gets JSON-encoded for storage otherwise.
    /// Encoding failure is treated the same as not having timings at all
    /// (this is a diagnostic feature, never load-bearing for saving the
    /// dictation itself), not a reason to fail the whole record.
    @discardableResult
    func record(
        text: String, rawText: String, targetAppBundleID: String?, duration: TimeInterval, engine: String,
        tokenTimings: [TokenTiming]? = nil
    ) -> DictationHistoryEntry {
        let confidenceData = tokenTimings.flatMap { try? JSONEncoder().encode($0) }
        let entry = DictationHistoryEntry(
            text: text,
            rawText: rawText,
            timestamp: Date(),
            targetAppBundleID: targetAppBundleID,
            duration: duration,
            engine: engine,
            confidenceData: confidenceData
        )
        context.insert(entry)
        save()
        return entry
    }

    func delete(_ entry: DictationHistoryEntry) {
        context.delete(entry)
        save()
    }

    func deleteAll() {
        do {
            try context.delete(model: DictationHistoryEntry.self)
            save()
        } catch {
            Log.app.error("Failed to clear dictation history: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save dictation history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
