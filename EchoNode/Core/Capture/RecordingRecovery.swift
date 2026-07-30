import Foundation
import Synchronization

/// Safety net against losing a long dictation to a crash or force-quit
/// mid-recording (M15 roadmap item).
///
/// While a dictation is capturing, its raw 16 kHz mono samples are also
/// spooled to a fixed on-disk file as they arrive — in addition to, not
/// instead of, `AudioTapProcessor`'s existing in-memory accumulation. A
/// clean `endSpool()` (any normal end of a dictation: transcribed, silent,
/// aborted, or failed — anything that isn't the process dying) deletes the
/// file again. It only survives to the next launch if the process never
/// got the chance to clean up, which is exactly the "did we crash mid-
/// recording?" signal `claimOrphanedRecording()` checks for.
///
/// Fixed path, deliberately not per-session: this only ever needs to answer
/// one question — was a recording in flight when the app last quit? — so at
/// most one orphaned file can exist regardless of how many dictations
/// happened before it.
final nonisolated class RecordingRecovery: @unchecked Sendable {
    private let fileHandle = Mutex<FileHandle?>(nil)
    private let baseDirectory: URL

    /// `baseDirectory` defaults to the real app-support directory; tests
    /// inject a temporary one (audit finding, `docs/AUDIT-2026-07-30.md`
    /// §4) so the spool → claim → delete contract gets real coverage
    /// without touching live app-support data.
    init(baseDirectory: URL = ModelStorage.appSupportDirectory) {
        self.baseDirectory = baseDirectory
    }

    private var spoolURL: URL {
        baseDirectory.appending(path: "recovery.raw", directoryHint: .notDirectory)
    }

    /// Creates a fresh spool file for a new recording. Best-effort: if this
    /// fails (e.g. disk full), the recording itself still proceeds normally —
    /// it just has no crash-recovery backup for this one session.
    func beginSpool() {
        let url = spoolURL
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try? FileHandle(forWritingTo: url)
        fileHandle.withLock { $0 = handle }
    }

    /// Appends one chunk's raw bytes. Safe to call from anywhere — guarded
    /// by `Mutex`, the same cross-thread-safety pattern `AudioTapProcessor`
    /// already uses for its own sample accumulator.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        fileHandle.withLock { handle in
            try? handle?.write(contentsOf: data)
        }
    }

    /// Call on every normal end of a recording — the backup is only useful
    /// until the recording finishes normally, at which point its transcript
    /// (or lack of one) is already on its way through the usual pipeline.
    func endSpool() {
        fileHandle.withLock { handle in
            try? handle?.close()
            handle = nil
        }
        try? FileManager.default.removeItem(at: spoolURL)
    }

    /// Synchronous by design: must fully claim (read, then delete) any
    /// orphaned file before this process's first `beginSpool()` call ever
    /// runs, so a new recording starting moments after launch can't
    /// overwrite the very file this is trying to recover — call this before
    /// hotkey monitoring activates, not from inside a `Task`.
    ///
    /// Discards a recording too short to be worth transcribing, using the
    /// same floor a live dictation's VAD trim uses.
    func claimOrphanedRecording() -> [Float]? {
        let url = spoolURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard samples.count >= SpeechTrimming.minimumTranscribableSamples else { return nil }
        Log.audio.info("Recovered an orphaned recording from a previous session: \(samples.count, privacy: .public) samples")
        return samples
    }
}
