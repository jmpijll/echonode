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
private final nonisolated class WriteSerial: Sendable {
    private let value = Mutex(0)

    var current: Int {
        value.withLock { $0 }
    }

    func bump() {
        value.withLock { $0 += 1 }
    }
}

@MainActor @Observable final class HistoryStore {
    @ObservationIgnored private let context: ModelContext
    /// `nil` means recordings are never kept (tests, the screenshot run).
    @ObservationIgnored let recordings: RecordingFiles?
    @ObservationIgnored private let keepsRecordings: @MainActor () -> Bool
    /// Awaited on the sweep's own executor before the folder is listed. Nothing
    /// in production waits here; a test uses it to hold a sweep open and record
    /// a dictation while it runs.
    @ObservationIgnored private let beforeSweep: @Sendable () async -> Void
    @ObservationIgnored private var pendingWrites: [UUID: Task<Void, Never>] = [:]
    /// Which "epoch" of decisions a write belongs to. A write remembers the
    /// value from when it started and may only attach its file if it is still
    /// current; clearing History or turning keeping off bumps it, so those
    /// decisions win over any encode still in flight, even if keeping is
    /// switched back on before it finishes.
    @ObservationIgnored private var writeGeneration = 0
    @ObservationIgnored private let writeSerial = WriteSerial()
    /// The names the folder sweeps in flight must leave alone; internal so a
    /// test can reserve a name in a running sweep (`HistoryClearTests`).
    @ObservationIgnored let purgeExclusions = PurgeExclusions()

    /// Bumps whenever kept audio is added or removed, so the "space used" line
    /// knows to re-measure.
    private(set) var recordingsRevision = 0
    /// Bumps when an entry's text is replaced in place; the Library's stats
    /// key on it, since the count and newest timestamp don't move for an edit.
    private(set) var textEdits = 0

    /// - Parameters:
    ///   - recordings: where kept recordings live; `nil` keeps none.
    ///   - keepsRecordings: whether "Keep recordings for 7 days" is on right now.
    ///   - beforeSweep: see `beforeSweep`; tests only.
    init(
        context: ModelContext,
        recordings: RecordingFiles? = nil,
        keepsRecordings: @escaping @MainActor () -> Bool = { false },
        beforeSweep: @escaping @Sendable () async -> Void = {}
    ) {
        self.context = context
        self.recordings = recordings
        self.keepsRecordings = keepsRecordings
        self.beforeSweep = beforeSweep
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
        tokenTimings: [TokenTiming]? = nil, audio: [Float]? = nil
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
        if let audio, let recordings, keepsRecordings() {
            attachAudio(audio, to: entry, in: recordings)
        }
        return entry
    }

    /// The text of the most recent entry, for putting it back on the clipboard.
    func latestText() -> String? {
        var descriptor = FetchDescriptor<DictationHistoryEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.text
    }

    /// Records that the user took the cleanup back: the raw transcript is what
    /// ended up in the field, so it becomes the entry's text.
    func markCleanupUndone(_ entry: DictationHistoryEntry) {
        entry.text = entry.rawText
        entry.cleanupUndone = true
        save()
        textEdits += 1
    }

    func delete(_ entry: DictationHistoryEntry) {
        if let name = entry.audioFileName {
            recordings?.remove(name)
            recordingsRevision += 1
        }
        context.delete(entry)
        save()
        // The row is gone, so its cached decode and highlight must not stay in
        // memory.
        ConfidenceHighlightCache.shared.removeAll()
    }

    /// Clears History: every entry, and every kept recording with it.
    ///
    /// Three orderings matter here. Invalidating in-flight encodes happens
    /// synchronously, before the first suspension point, so a write that
    /// finishes while the files are being deleted still sees a stale
    /// generation and removes its own file. Clearing the rows first makes the
    /// Library update at once and leaves no entry pointing at a file, so a
    /// crash mid-delete only leaves unlinked files for the launch sweep. And
    /// the sweep that follows protects the names of recordings made from that
    /// point on, so a dictation recorded while this runs keeps its file.
    ///
    /// The deletion itself runs off the main actor — enumerating the folder,
    /// checking each path and unlinking the files is real disk work, and the
    /// Clear All button used to do all of it on the UI thread.
    func deleteAll() async {
        invalidatePendingWrites()
        do {
            try context.delete(model: DictationHistoryEntry.self)
            save()
        } catch {
            Log.app.error("Failed to clear dictation history: \(error.localizedDescription, privacy: .public)")
        }
        if let recordings {
            await sweep(recordings)
        }
        // Bumped after the files are gone, so the "space used" line that keys
        // on it re-measures the emptied folder rather than a half-deleted one.
        recordingsRevision += 1
        ConfidenceHighlightCache.shared.removeAll()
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
        save()
        textEdits += 1
        // The highlight the cache holds describes the text that is now gone.
        ConfidenceHighlightCache.shared.removeAll()
    }

    // MARK: - Kept recordings

    private func invalidatePendingWrites() {
        writeGeneration += 1
    }

    /// One folder sweep, with the names of recordings still being written held
    /// back. The exclusion set is registered before the first suspension point,
    /// so an encode that starts from here on reserves its names in a set this
    /// sweep reads — and only this sweep: a later one deletes what this sweep
    /// began before.
    private func sweep(_ recordings: RecordingFiles) async {
        let purge = purgeExclusions.register()
        defer { purgeExclusions.unregister(purge) }
        await Self.removeAll(recordings, excluding: purgeExclusions, for: purge, before: beforeSweep)
    }

    private func attachAudio(_ audio: [Float], to entry: DictationHistoryEntry, in recordings: RecordingFiles) {
        let id = UUID()
        let generation = writeGeneration
        // Reserved here, before the encode starts: a sweep already running must
        // not unlink the finished file or the `.part` one it is built under.
        let name = RecordingFiles.fileName(date: recordings.now(), id: id)
        purgeExclusions.protect(name, RecordingFiles.partialFileName(for: name))
        writeSerial.bump()
        pendingWrites[id] = Task { [weak self] in
            let written = await Self.writeRecording(audio, named: name, using: recordings)
            guard let self else { return }
            pendingWrites[id] = nil
            guard written else { return }
            // History was cleared or keeping was turned off while the file was
            // being encoded, or the entry itself was deleted: nothing may
            // point at the file then, and it must not outlive that decision.
            guard generation == writeGeneration, entry.modelContext != nil, !entry.isDeleted, keepsRecordings() else {
                recordings.remove(name)
                return
            }
            entry.audioFileName = name
            save()
            recordingsRevision += 1
        }
    }

    /// Encoding is CPU and disk work, so it runs on the concurrent pool.
    @concurrent
    private static func writeRecording(_ audio: [Float], named name: String, using recordings: RecordingFiles) async -> Bool {
        do {
            try recordings.write(audio, named: name)
            return true
        } catch {
            Log.audio.error("Could not keep the recording: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Waits for recordings still being encoded to finish attaching.
    func settleRecordingWrites() async {
        for task in Array(pendingWrites.values) {
            await task.value
        }
    }

    /// Brings the folder back in line with the setting and with History: run at
    /// launch and periodically, so a quit or crash between a decision and its
    /// cleanup is finished next time.
    ///
    /// - Keeping off: every recording goes, whatever its age.
    /// - Keeping on: recordings past 7 days go, then any file no entry links to
    ///   (an encode that finished just before a crash). Whatever the outcome,
    ///   links whose file is gone are cleared.
    func reconcileRecordings() async {
        guard let recordings else { return }
        if keepsRecordings() {
            await Self.purge(recordings)
            await deleteUnlinkedRecordings()
        } else {
            invalidatePendingWrites()
            await sweep(recordings)
        }
        forgetMissingRecordings()
    }

    @concurrent
    private static func purge(_ recordings: RecordingFiles) async {
        let removed = recordings.purgeExpired()
        if removed > 0 {
            Log.app.info("Removed \(removed, privacy: .public) expired recording(s)")
        }
    }

    /// Deletes files no entry links to. The main actor only snapshots the
    /// linked names (and skips the sweep while any encode is in flight, since a
    /// finished file is unlinked until its write attaches it); the listing and
    /// deleting happen on the concurrent pool, which stops as soon as a new
    /// write has started since the snapshot (the serial is read with it, on the main actor). Any file such a write creates
    /// appears after that start, so it is either not listed or caught by the
    /// check before the delete.
    func deleteUnlinkedRecordings() async {
        guard let recordings, pendingWrites.isEmpty else { return }
        var descriptor = FetchDescriptor<DictationHistoryEntry>(predicate: #Predicate { $0.audioFileName != nil })
        descriptor.propertiesToFetch = [\.audioFileName]
        guard let linked = try? context.fetch(descriptor) else { return }
        let seen = writeSerial.current
        await Self.removeUnlinked(recordings, keeping: Set(linked.compactMap(\.audioFileName)), serial: writeSerial, seen: seen)
    }

    @concurrent
    private static func removeUnlinked(
        _ recordings: RecordingFiles, keeping: Set<String>, serial: WriteSerial, seen: Int
    ) async {
        recordings.removeAll(except: keeping, while: { serial.current == seen })
    }

    /// Turning "Keep recordings" off: deletes every kept recording and clears
    /// the links, leaving the History text alone. Always do this, whatever the
    /// space-used figure says: an encode still in flight has no file yet, and
    /// invalidating it is what stops it landing afterwards.
    func deleteAllRecordings() async {
        guard let recordings else { return }
        invalidatePendingWrites()
        await sweep(recordings)
        forgetMissingRecordings()
    }

    @concurrent
    private static func removeAll(
        _ recordings: RecordingFiles,
        excluding exclusions: PurgeExclusions,
        for purge: UUID,
        before: @Sendable () async -> Void
    ) async {
        await before()
        recordings.removeAll(excluding: { exclusions.protects($0, for: purge) })
    }

    /// Checked on the main actor at the moment of clearing, so it can't race
    /// an attach that lands while a purge is running.
    private func forgetMissingRecordings() {
        guard let recordings else { return }
        let descriptor = FetchDescriptor<DictationHistoryEntry>(predicate: #Predicate { $0.audioFileName != nil })
        guard let linked = try? context.fetch(descriptor) else { return }
        var changed = false
        for entry in linked {
            if let name = entry.audioFileName, !recordings.contains(name) {
                entry.audioFileName = nil
                changed = true
            }
        }
        if changed {
            save()
        }
        recordingsRevision += 1
    }

    /// Bytes of kept recordings, measured off the main thread.
    func recordingsByteCount() async -> Int64 {
        guard let recordings else { return 0 }
        return await Self.measure(recordings)
    }

    @concurrent
    private static func measure(_ recordings: RecordingFiles) async -> Int64 {
        recordings.totalBytes()
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Log.app.error("Failed to save dictation history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
