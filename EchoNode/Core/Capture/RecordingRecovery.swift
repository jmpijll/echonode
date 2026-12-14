import Foundation
import Synchronization

/// Destination for the spooled samples of one recording. Called only from
/// `RecordingRecovery`'s serial writer queue, so implementations need no
/// locking; the seam exists so tests can substitute a slow or failing sink.
nonisolated protocol RecoverySink: AnyObject, Sendable {
    func write(_ samples: [Float]) throws
    func close()
}

/// Appends raw Float32 bytes to the spool file.
final nonisolated class FileRecoverySink: RecoverySink, @unchecked Sendable {
    private let handle: FileHandle

    init?(url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        self.handle = handle
    }

    func write(_ samples: [Float]) throws {
        try samples.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            try handle.write(contentsOf: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: raw.count, deallocator: .none))
        }
    }

    func close() {
        try? handle.close()
    }
}

/// Safety net against losing a long dictation to a crash or force-quit
/// mid-recording.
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
///
/// Disk I/O never runs on the audio tap thread. `append` only hands the
/// chunk to a serial writer queue; opening, writing, closing and deleting
/// the spool all happen there, in the order they were requested, so a
/// recording that starts right after another ends can never see (or delete)
/// the previous recording's file. The queue is bounded in total, across
/// recordings: when the disk falls further behind than `maxPendingBytes`
/// (counting every recording whose writes are still queued), the spool for
/// the recording being captured stops accepting audio (what is already on
/// disk stays) and the problem is logged — capture and transcription are
/// never blocked or altered by it. Capacity returns as queued writes finish.
final nonisolated class RecordingRecovery: @unchecked Sendable {
    typealias SinkFactory = @Sendable (URL) -> (any RecoverySink)?

    /// One recording's spool. `sink` and `failed` belong to the writer queue;
    /// the atomics are the only state the tap thread touches.
    fileprivate final class Session: @unchecked Sendable {
        var sink: (any RecoverySink)?
        var failed = false
        let overflowed = Atomic<Bool>(false)
    }

    /// Names one recording's spool, so a chunk that was already on its way
    /// when that recording ended can't land in the next one's.
    struct SpoolHandle: Sendable {
        fileprivate let session: Session
    }

    private let current = Mutex<Session?>(nil)
    /// Bytes queued but not yet written (or discarded), across every session:
    /// a stalled disk can't be made to hold more than `maxPendingBytes` in
    /// total by stopping and restarting recordings.
    private let pendingBytes = Atomic<Int>(0)
    private let queue = DispatchQueue(label: "nl.jmpijll.echonode.recovery-writer", qos: .utility)
    private let baseDirectory: URL
    private let makeSink: SinkFactory
    private let maxPendingBytes: Int

    /// `baseDirectory` defaults to the real app-support directory; tests
    /// inject a temporary one so the spool → claim → delete contract gets real coverage
    /// without touching live app-support data. 4 MiB is about a minute of
    /// 16 kHz Float32 audio.
    init(
        baseDirectory: URL = ModelStorage.appSupportDirectory,
        maxPendingBytes: Int = 4 << 20,
        makeSink: @escaping SinkFactory = { FileRecoverySink(url: $0) }
    ) {
        self.baseDirectory = baseDirectory
        self.maxPendingBytes = maxPendingBytes
        self.makeSink = makeSink
    }

    private var spoolURL: URL {
        baseDirectory.appending(path: "recovery.raw", directoryHint: .notDirectory)
    }

    /// Starts a fresh spool for a new recording. Best-effort: if the file
    /// can't be created (e.g. disk full), the recording itself still
    /// proceeds normally — it just has no crash-recovery backup for this one
    /// session. Returns immediately; the file is created on the writer queue,
    /// ahead of any chunk appended afterwards.
    @discardableResult
    func beginSpool() -> SpoolHandle {
        let session = Session()
        let previous = current.withLock { slot in
            let old = slot
            slot = session
            return old
        }
        let url = spoolURL
        let makeSink = makeSink
        queue.async {
            previous?.sink?.close()
            previous?.sink = nil
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            } catch {
                Log.audio.error("Recording backup directory could not be created: \(error.localizedDescription, privacy: .public)")
            }
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                Log.audio.error("Recording backup file could not be created; this recording has no crash recovery")
                return
            }
            session.sink = makeSink(url)
            if session.sink == nil {
                Log.audio.error("Recording backup file could not be opened; this recording has no crash recovery")
            }
        }
        return SpoolHandle(session: session)
    }

    /// Queues one chunk for the spool. Safe to call from the audio tap
    /// thread: it never touches the disk and never waits on it.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty, let session = current.withLock({ $0 }) else { return }
        enqueue(samples, in: session)
    }

    /// Like `append(_:)`, but only if `handle`'s recording is still the one being
    /// spooled. The check and the hand-over to the writer happen under the same
    /// lock `beginSpool` and `endSpool` take, so a late chunk from a recording
    /// that has ended is dropped rather than written into its successor.
    func append(_ samples: [Float], to handle: SpoolHandle) {
        guard !samples.isEmpty else { return }
        current.withLock { slot in
            guard slot === handle.session else { return }
            enqueue(samples, in: handle.session)
        }
    }

    private func enqueue(_ samples: [Float], in session: Session) {
        guard !session.overflowed.load(ordering: .relaxed) else { return }
        let bytes = samples.count * MemoryLayout<Float>.size
        let pending = pendingBytes.wrappingAdd(bytes, ordering: .relaxed).newValue
        guard pending <= maxPendingBytes else {
            pendingBytes.wrappingSubtract(bytes, ordering: .relaxed)
            // Once a chunk is dropped every later one is too, so the spool
            // never contains a gap.
            if !session.overflowed.exchange(true, ordering: .relaxed) {
                DispatchQueue.global(qos: .utility).async {
                    Log.audio.error("Recording backup fell behind the disk and was stopped; the recording itself is unaffected")
                }
            }
            return
        }
        queue.async {
            defer { self.pendingBytes.wrappingSubtract(bytes, ordering: .relaxed) }
            guard !session.failed, let sink = session.sink else { return }
            do {
                try sink.write(samples)
            } catch {
                session.failed = true
                Log.audio.error("Recording backup write failed and was stopped: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Call on every normal end of a recording — the backup is only useful
    /// until the recording finishes normally, at which point its transcript
    /// (or lack of one) is already on its way through the usual pipeline.
    ///
    /// Never waits on the disk: it only queues "write what is pending, close,
    /// delete the file" behind the chunks already queued, so `stop()` can
    /// return its samples even while a write is stalled. A recording started
    /// right afterwards queues behind this cleanup, so it can't see or delete
    /// this one's file. If the process dies before the cleanup runs (a stalled
    /// disk, a quit), the file survives and launch recovery treats it as any
    /// other orphan.
    func endSpool() {
        let session = current.withLock { slot in
            let old = slot
            slot = nil
            return old
        }
        let url = spoolURL
        queue.async {
            session?.sink?.close()
            session?.sink = nil
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Waits up to `timeout` seconds for everything queued so far (including a
    /// pending `endSpool` cleanup) to finish; `false` if the disk is still
    /// busy. For app termination, where a brief bounded wait avoids leaving a
    /// spurious orphan behind without ever hanging the quit.
    ///
    /// Waiting on the work item makes a best-effort QoS boost for it and the
    /// work queued before it on the serial writer queue.
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let drained = DispatchWorkItem {}
        queue.async(execute: drained)
        return drained.wait(timeout: .now() + timeout) == .success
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
        // Anything already queued must land before the file is read.
        queue.sync {}
        let url = spoolURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard samples.count >= SpeechTrimming.minimumTranscribableSamples else { return nil }
        Log.audio.info("Recovered an orphaned recording from a previous session: \(samples.count, privacy: .public) samples")
        return samples
    }
}
