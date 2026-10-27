import FluidAudio
import Foundation
import Observation
import SwiftData

/// Thin wrapper around a `ModelContext` for recording and managing dictation
/// history — keeps SwiftData specifics out of `DictationCoordinator` and
/// gives tests an in-memory container to exercise against.
///
/// It also owns the link between an entry and its kept recording
/// ("Keep recordings for 7 days"): audio is attached when a dictation is
/// recorded, and deleting an entry deletes its audio.
@MainActor @Observable final class HistoryStore {
    @ObservationIgnored private let context: ModelContext
    /// `nil` means recordings are never kept (tests, the screenshot run).
    @ObservationIgnored let recordings: RecordingFiles?
    @ObservationIgnored private let keepsRecordings: @MainActor () -> Bool
    @ObservationIgnored private var pendingWrites: [UUID: Task<Void, Never>] = [:]

    /// Bumps whenever kept audio is added or removed, so the "space used" line
    /// knows to re-measure.
    private(set) var recordingsRevision = 0
    /// Bumps when an entry's text is replaced in place; the Library's stats
    /// key on it, since the count and newest timestamp don't move for an edit.
    private(set) var textEdits = 0

    /// - Parameters:
    ///   - recordings: where kept recordings live; `nil` keeps none.
    ///   - keepsRecordings: whether "Keep recordings for 7 days" is on right now.
    init(context: ModelContext, recordings: RecordingFiles? = nil, keepsRecordings: @escaping @MainActor () -> Bool = { false }) {
        self.context = context
        self.recordings = recordings
        self.keepsRecordings = keepsRecordings
    }

    /// `engine` is a plain string, not `TranscriptionEngineKind` — most
    /// callers pass `someEngine.rawValue`, but a Transform has no ASR
    /// engine at all and passes its own marker instead. `HistoryRow`
    /// already only renders an engine badge when the stored value happens to
    /// match a real `TranscriptionEngineKind` case, so an unrecognized
    /// marker like that one simply shows no badge, which is the correct,
    /// honest result rather than a fake engine name.
    /// `tokenTimings` (Settings → General → Advanced) is `nil` for any caller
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

    func delete(_ entry: DictationHistoryEntry) {
        if let name = entry.audioFileName {
            recordings?.remove(name)
            recordingsRevision += 1
        }
        context.delete(entry)
        save()
    }

    func deleteAll() {
        recordings?.removeAll()
        recordingsRevision += 1
        do {
            try context.delete(model: DictationHistoryEntry.self)
            save()
        } catch {
            Log.app.error("Failed to clear dictation history: \(error.localizedDescription, privacy: .public)")
        }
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
    }

    // MARK: - Kept recordings

    private func attachAudio(_ audio: [Float], to entry: DictationHistoryEntry, in recordings: RecordingFiles) {
        let id = UUID()
        pendingWrites[id] = Task { [weak self] in
            let name = await Self.writeRecording(audio, using: recordings)
            guard let self else { return }
            pendingWrites[id] = nil
            guard let name else { return }
            // The entry may have been deleted, or the setting turned off,
            // while the file was being encoded; nothing may point at it then.
            guard entry.modelContext != nil, !entry.isDeleted, keepsRecordings() else {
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
    private static func writeRecording(_ audio: [Float], using recordings: RecordingFiles) async -> String? {
        do {
            return try recordings.write(audio)
        } catch {
            Log.audio.error("Could not keep the recording: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Waits for recordings still being encoded to finish attaching.
    func settleRecordingWrites() async {
        for task in Array(pendingWrites.values) {
            await task.value
        }
    }

    /// Deletes recordings older than the retention period, then forgets the
    /// link on any entry whose file is gone. Run at launch and periodically.
    func purgeExpiredRecordings() async {
        guard let recordings else { return }
        await Self.purge(recordings)
        forgetMissingRecordings()
    }

    @concurrent
    private static func purge(_ recordings: RecordingFiles) async {
        let removed = recordings.purgeExpired()
        if removed > 0 {
            Log.app.info("Removed \(removed, privacy: .public) expired recording(s)")
        }
    }

    /// Turning "Keep recordings" off: deletes every kept recording and clears
    /// the links, leaving the History text alone.
    func deleteAllRecordings() async {
        guard let recordings else { return }
        await Self.removeAll(recordings)
        forgetMissingRecordings()
    }

    @concurrent
    private static func removeAll(_ recordings: RecordingFiles) async {
        recordings.removeAll()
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
