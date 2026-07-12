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

    @discardableResult
    func record(
        text: String, rawText: String, targetAppBundleID: String?, duration: TimeInterval, engine: TranscriptionEngineKind
    ) -> DictationHistoryEntry {
        let entry = DictationHistoryEntry(
            text: text,
            rawText: rawText,
            timestamp: Date(),
            targetAppBundleID: targetAppBundleID,
            duration: duration,
            engine: engine.rawValue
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
