import Foundation
import SwiftData

/// Kept-recordings attachment, sweeping, and periodic reconciliation for `HistoryStore`.
extension HistoryStore {
    func invalidatePendingWrites() {
        writeGeneration += 1
    }

    /// One folder sweep, with the names of recordings still being written held
    /// back. The exclusion set is registered before the first suspension point,
    /// so an encode that starts from here on reserves its names in a set this
    /// sweep reads — and only this sweep: a later one deletes what this sweep
    /// began before.
    func sweep(_ recordings: RecordingFiles) async {
        let purge = purgeExclusions.register()
        defer { purgeExclusions.unregister(purge) }
        let failed = await Self.removeAll(recordings, excluding: purgeExclusions, for: purge, before: beforeSweep)
        if !failed.isEmpty {
            Log.audio.warning(
                "Could not remove \(failed.count, privacy: .public) recording(s) during sweep; will retry on next reconcile"
            )
        }
    }

    func attachAudio(_ audio: [Float], to entry: DictationHistoryEntry, in recordings: RecordingFiles) {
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
            guard save() else {
                context.rollback()
                recordings.remove(name)
                return
            }
            bumpRecordingsRevision()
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

    /// Deletes files no entry links to. Fails closed if fetching linked rows
    /// throws so a database error is never mistaken for an empty history.
    @discardableResult
    func deleteUnlinkedRecordings() async -> Bool {
        guard let recordings, pendingWrites.isEmpty else { return true }
        var descriptor = FetchDescriptor<DictationHistoryEntry>(predicate: #Predicate { $0.audioFileName != nil })
        descriptor.propertiesToFetch = [\.audioFileName]
        let linked: [DictationHistoryEntry]
        do {
            linked = try performFetch(context, descriptor)
        } catch {
            Log.app.error("Failed to fetch linked recordings; skipping orphan sweep: \(error.localizedDescription, privacy: .public)")
            return false
        }
        let seen = writeSerial.current
        let failed = await Self.removeUnlinked(
            recordings, keeping: Set(linked.compactMap(\.audioFileName)), serial: writeSerial, seen: seen
        )
        if !failed.isEmpty {
            Log.audio.warning(
                "Could not remove \(failed.count, privacy: .public) unlinked recording(s); will retry on next reconcile"
            )
        }
        return failed.isEmpty
    }

    @concurrent
    private static func removeUnlinked(
        _ recordings: RecordingFiles, keeping: Set<String>, serial: HistoryWriteSerial, seen: Int
    ) async -> [String] {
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
    ) async -> [String] {
        await before()
        return recordings.removeAll(excluding: { exclusions.protects($0, for: purge) })
    }

    /// Checked on the main actor at the moment of clearing, so it can't race
    /// an attach that lands while a purge is running.
    func forgetMissingRecordings() {
        guard let recordings else { return }
        let descriptor = FetchDescriptor<DictationHistoryEntry>(predicate: #Predicate { $0.audioFileName != nil })
        let linked: [DictationHistoryEntry]
        do {
            linked = try performFetch(context, descriptor)
        } catch {
            Log.app.error("Failed to fetch linked recordings while checking missing files: \(error.localizedDescription, privacy: .public)")
            return
        }
        var changed = false
        for entry in linked {
            if let name = entry.audioFileName, !recordings.contains(name) {
                entry.audioFileName = nil
                changed = true
            }
        }
        if changed, !save() {
            context.rollback()
            return
        }
        bumpRecordingsRevision()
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
}
