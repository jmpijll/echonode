import FluidAudio
import Foundation
import Observation
import SwiftData
import Synchronization

/// Thin wrapper around a `ModelContext` for recording and managing dictation
/// history — keeps SwiftData specifics out of `DictationCoordinator` and
/// gives tests an in-memory container to exercise against.
///
/// It also owns the link between an entry and its kept recording
/// ("Keep recordings for 7 days"): audio is attached when a dictation is
/// recorded, and deleting an entry deletes its audio.
/// A counter the background orphan sweep reads off the main actor to learn
/// that a write has started since it took its snapshot.
final nonisolated class HistoryWriteSerial: Sendable {
    private let value = Mutex(0)

    var current: Int {
        value.withLock { $0 }
    }

    func bump() {
        value.withLock { $0 += 1 }
    }
}

@MainActor @Observable final class HistoryStore {
    @ObservationIgnored let context: ModelContext
    /// `nil` means recordings are never kept (tests, the screenshot run, or
    /// volatile in-memory storage fallback).
    @ObservationIgnored let recordings: RecordingFiles?
    /// `true` when this store persists to disk; `false` when backed only by a
    /// volatile in-memory fallback container.
    @ObservationIgnored let isPersistent: Bool
    @ObservationIgnored let keepsRecordings: @MainActor () -> Bool
    /// Awaited on the sweep's own executor before the folder is listed. Nothing
    /// in production waits here; a test uses it to hold a sweep open and record
    /// a dictation while it runs.
    @ObservationIgnored let beforeSweep: @Sendable () async -> Void
    @ObservationIgnored private let performSave: @MainActor (ModelContext) throws -> Void
    @ObservationIgnored let performFetch: @MainActor (
        ModelContext, FetchDescriptor<DictationHistoryEntry>
    ) throws -> [DictationHistoryEntry]
    @ObservationIgnored var pendingWrites: [UUID: Task<Void, Never>] = [:]
    /// Which "epoch" of decisions a write belongs to. A write remembers the
    /// value from when it started and may only attach its file if it is still
    /// current; clearing History or turning keeping off bumps it, so those
    /// decisions win over any encode still in flight, even if keeping is
    /// switched back on before it finishes.
    @ObservationIgnored var writeGeneration = 0
    @ObservationIgnored let writeSerial = HistoryWriteSerial()
    /// The names the folder sweeps in flight must leave alone; internal so a
    /// test can reserve a name in a running sweep (`HistoryClearTests`).
    @ObservationIgnored let purgeExclusions = PurgeExclusions()

    /// Bumps whenever kept audio is added or removed, so the "space used" line
    /// knows to re-measure.
    private(set) var recordingsRevision = 0
    /// Bumps when an entry's text is replaced in place; the Library's stats
    /// key on it, since the count and newest timestamp don't move for an edit.
    private(set) var textEdits = 0
    /// Whether the most recent `save()` committed cleanly. Checked by recovery
    /// so a claimed spool is never acknowledged when recording to History failed.
    private(set) var lastSaveSucceeded = true

    /// - Parameters:
    ///   - recordings: where kept recordings live; `nil` keeps none.
    ///   - isPersistent: whether the backing SwiftData store persists across launches.
    ///   - keepsRecordings: whether "Keep recordings for 7 days" is on right now.
    ///   - beforeSweep: see `beforeSweep`; tests only.
    ///   - saveContext: commits the SwiftData context; injectable for fault tests.
    ///   - fetchEntries: fetches history entries; injectable for fault tests.
    init(
        context: ModelContext,
        recordings: RecordingFiles? = nil,
        isPersistent: Bool = true,
        keepsRecordings: @escaping @MainActor () -> Bool = { false },
        beforeSweep: @escaping @Sendable () async -> Void = {},
        saveContext: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() },
        fetchEntries: @escaping @MainActor (
            ModelContext, FetchDescriptor<DictationHistoryEntry>
        ) throws -> [DictationHistoryEntry] = { try $0.fetch($1) }
    ) {
        self.context = context
        self.recordings = recordings
        self.isPersistent = isPersistent
        self.keepsRecordings = keepsRecordings
        self.beforeSweep = beforeSweep
        performSave = saveContext
        performFetch = fetchEntries
    }

    /// `engine` is a plain string, not `TranscriptionEngineKind` — most
    /// callers pass `someEngine.rawValue`, but a Transform has no ASR
    /// engine at all and passes its own marker instead. `HistoryRow`
    /// already only renders an engine badge when the stored value happens to
    /// match a real `TranscriptionEngineKind` case, so an unrecognized
    /// marker like that one simply shows no badge, which is the correct,
    /// honest result rather than a fake engine name.
    /// `tokenTimings` (Settings → Dictation) is `nil` for any caller
    /// that doesn't have per-word confidence data — most call sites, since
    /// the feature is opt-in — and gets JSON-encoded for storage otherwise.
    /// Encoding failure is treated the same as not having timings at all
    /// (this is a diagnostic feature, never load-bearing for saving the
    /// dictation itself), not a reason to fail the whole record.
    /// `audio` is the dictation's 16 kHz mono samples; it is kept (encoded off
    /// the main thread, attached when done) only while the setting is on.
    @discardableResult
    func record(
        text: String, rawText: String, targetAppBundleID: String?, duration: TimeInterval, engine: String,
        tokenTimings: [TokenTiming]? = nil, audio: [Float]? = nil, recoveryID: String? = nil
    ) -> DictationHistoryEntry {
        let confidenceData = tokenTimings.flatMap { try? JSONEncoder().encode($0) }
        let entry = DictationHistoryEntry(
            text: text,
            rawText: rawText,
            timestamp: Date(),
            targetAppBundleID: targetAppBundleID,
            duration: duration,
            engine: engine,
            confidenceData: confidenceData,
            recoveryID: recoveryID
        )
        context.insert(entry)
        guard save() else {
            context.rollback()
            return entry
        }
        if let audio, let recordings, keepsRecordings() {
            attachAudio(audio, to: entry, in: recordings)
        }
        return entry
    }

    /// Whether a History entry with `recoveryID` already exists. Returns `nil`
    /// if the fetch fails so callers can fail closed rather than assume empty.
    func containsRecoveryEntry(id recoveryID: String) -> Bool? {
        var descriptor = FetchDescriptor<DictationHistoryEntry>(
            predicate: #Predicate { $0.recoveryID == recoveryID }
        )
        descriptor.fetchLimit = 1
        do {
            return try !performFetch(context, descriptor).isEmpty
        } catch {
            Log.app.error("Failed to check existing recovery entry: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The text of the most recent entry, for putting it back on the clipboard.
    func latestText() -> String? {
        var descriptor = FetchDescriptor<DictationHistoryEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        do {
            return try performFetch(context, descriptor).first?.text
        } catch {
            Log.app.error("Failed to fetch latest dictation text: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Records that the user took the cleanup back: the raw transcript is what
    /// ended up in the field, so it becomes the entry's text.
    func markCleanupUndone(_ entry: DictationHistoryEntry) {
        entry.text = entry.rawText
        entry.cleanupUndone = true
        guard save() else {
            context.rollback()
            return
        }
        textEdits += 1
    }

    @discardableResult
    func delete(_ entry: DictationHistoryEntry) -> Bool {
        let audioFileName = entry.audioFileName
        context.delete(entry)
        guard save() else {
            context.rollback()
            return false
        }
        if let audioFileName, let recordings, recordings.remove(audioFileName) {
            recordingsRevision += 1
        }
        // The row is gone, so its cached decode and highlight must not stay in
        // memory.
        ConfidenceHighlightCache.shared.removeAll()
        return true
    }

    /// Clears History: every entry, and every kept recording with it.
    ///
    /// Rows are staged individually on `context` (not via SwiftData's batch
    /// `delete(model:)`, which can delete directly from the store before
    /// `save()`/`rollback()` run) and committed before any destructive file
    /// cleanup. Once committed, in-flight encodes are invalidated synchronously
    /// before the first suspension point and the off-main-actor sweep protects
    /// recordings started from that point on via `PurgeExclusions`.
    @discardableResult
    func deleteAll() async -> Bool {
        let entries: [DictationHistoryEntry]
        do {
            entries = try performFetch(context, FetchDescriptor<DictationHistoryEntry>())
        } catch {
            Log.app.error("Failed to fetch dictation history to clear: \(error.localizedDescription, privacy: .public)")
            return false
        }
        for entry in entries {
            context.delete(entry)
        }
        guard save() else {
            context.rollback()
            return false
        }
        invalidatePendingWrites()
        ConfidenceHighlightCache.shared.removeAll()
        if let recordings {
            await sweep(recordings)
        }
        // Bumped after the files are gone, so the "space used" line that keys
        // on it re-measures the emptied folder rather than a half-deleted one.
        recordingsRevision += 1
        return true
    }

    /// Replaces an entry's text with another transcription of the same audio
    /// (Library → Transcribe Again). The previous text is not kept; callers
    /// only do this on an explicit choice. The word timings described the old
    /// transcript, so they go too.
    func replaceText(of entry: DictationHistoryEntry, text: String, rawText: String, engine: String) {
        entry.text = text
        entry.rawText = rawText
        entry.engine = engine
        entry.confidenceData = nil
        guard save() else {
            context.rollback()
            return
        }
        textEdits += 1
        // The highlight the cache holds describes the text that is now gone.
        ConfidenceHighlightCache.shared.removeAll()
    }

    func bumpRecordingsRevision() {
        recordingsRevision += 1
    }

    @discardableResult
    func save() -> Bool {
        do {
            try performSave(context)
            lastSaveSucceeded = true
            return true
        } catch {
            lastSaveSucceeded = false
            Log.app.error("Failed to save dictation history: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
