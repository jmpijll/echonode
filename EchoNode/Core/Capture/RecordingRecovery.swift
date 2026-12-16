import Darwin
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
/// spooled to a per-session on-disk file (`recovery-<UUID>.raw`) as they arrive
/// — in addition to, not instead of, `AudioTapProcessor`'s existing in-memory
/// accumulation. A clean `endSpool()` (any normal end of a dictation:
/// transcribed, silent, aborted, or failed — anything that isn't the process
/// dying) deletes that session's file again. It only survives to the next
/// launch if the process never got the chance to clean up, which is the
/// "did we crash mid-recording?" signal launch recovery checks for.
///
/// Each recording writes to its own unique `recovery-<UUID>.raw` path so a new
/// recording can never overwrite an unpromoted orphan from a previous launch
/// (legacy `recovery.raw` and `recovery-claimed.raw` files are still recognized
/// on upgrade). At launch, `claimPendingSpoolReferences()` synchronously
/// promotes active spools to unique `recovery-claimed-<UUID>.raw` names before
/// hotkey monitoring starts, and `readClaimedSpool(_:)` loads each claimed
/// spool's PCM samples lazily off the main actor one at a time.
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
    /// `url` is immutable and unique to this session so a new recording can
    /// never overwrite an unpromoted orphan from a previous launch.
    fileprivate final class Session: @unchecked Sendable {
        let url: URL
        var sink: (any RecoverySink)?
        var failed = false
        let overflowed = Atomic<Bool>(false)

        init(url: URL) {
            self.url = url
        }
    }

    /// Names one recording's spool, so a chunk that was already on its way
    /// when that recording ended can't land in the next one's.
    struct SpoolHandle: Sendable {
        fileprivate let session: Session

        var url: URL {
            session.url
        }
    }

    /// Upper bound on a recovery spool read: the 20-minute recording cap plus a
    /// one-minute margin for auto-stop latency, in 16 kHz Float32 bytes.
    static let defaultMaxRecoveryBytes = Int(
        (SpeechTrimming.maximumRecordingDuration + 60) * AudioTapProcessor.targetSampleRate
    ) * MemoryLayout<Float>.size

    /// Maximum failed transcription attempts before a claimed spool is moved to
    /// `QuarantinedRecovery/` so it stops failing on every launch.
    static let maxRetryAttempts = 3
    static let quarantineDirectoryName = "QuarantinedRecovery"

    private let current = Mutex<Session?>(nil)
    /// Bytes queued but not yet written (or discarded), across every session:
    /// a stalled disk can't be made to hold more than `maxPendingBytes` in
    /// total by stopping and restarting recordings.
    private let pendingBytes = Atomic<Int>(0)
    let queue = DispatchQueue(label: "nl.jmpijll.echonode.recovery-writer", qos: .utility)
    let baseDirectory: URL
    private let makeSink: SinkFactory
    private let maxPendingBytes: Int
    let maxRecoveryBytes: Int
    // Tests can simulate a failed acknowledgement after History has saved.
    let removeClaimedFile: (@Sendable (URL) throws -> Void)?

    /// `baseDirectory` defaults to the real app-support directory; tests
    /// inject a temporary one so the spool → claim → acknowledge contract gets
    /// real coverage without touching live app-support data. 4 MiB is about a
    /// minute of 16 kHz Float32 audio.
    init(
        baseDirectory: URL = ModelStorage.appSupportDirectory,
        maxPendingBytes: Int = 4 << 20,
        maxRecoveryBytes: Int = RecordingRecovery.defaultMaxRecoveryBytes,
        makeSink: @escaping SinkFactory = { FileRecoverySink(url: $0) },
        removeClaimedFile: (@Sendable (URL) throws -> Void)? = nil
    ) {
        self.baseDirectory = baseDirectory
        self.maxPendingBytes = maxPendingBytes
        self.maxRecoveryBytes = maxRecoveryBytes
        self.makeSink = makeSink
        self.removeClaimedFile = removeClaimedFile
    }

    /// Directory where unreadable spools or spools that exhausted their retry
    /// budget are moved so they never loop across launches.
    var quarantineDirectory: URL {
        baseDirectory.appending(path: Self.quarantineDirectoryName, directoryHint: .isDirectory)
    }

    #if DEBUG
        /// Legacy fixed spool path from earlier releases; exposed for tests
        /// that exercise upgrade/corrupt-file recovery paths.
        var spoolURL: URL {
            baseDirectory.appending(path: Self.legacySpoolFileName, directoryHint: .notDirectory)
        }

        var legacyClaimedURL: URL {
            baseDirectory.appending(path: Self.legacyClaimedFileName, directoryHint: .notDirectory)
        }
    #endif

    /// Starts a fresh spool at a unique filename for a new recording.
    /// Best-effort: if the file can't be created (e.g. disk full), the
    /// recording itself still proceeds normally — it just has no crash-recovery
    /// backup for this one session.
    @discardableResult
    func beginSpool() -> SpoolHandle {
        let url = baseDirectory.appending(path: Self.makeActiveSpoolFileName(), directoryHint: .notDirectory)
        let session = Session(url: url)
        let previous = current.withLock { slot in
            let old = slot
            slot = session
            return old
        }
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

    /// Queues one chunk for `handle`'s spool if that recording is still the
    /// active one. The check and hand-over happen under the same lock
    /// `beginSpool` and `endSpool` take, so a late chunk from a recording that
    /// has ended is dropped rather than written into its successor.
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
    /// this one's file. If cleanup is interrupted or fails, launch recovery
    /// treats a remaining backup as any other orphan.
    func endSpool() {
        let session = current.withLock { slot in
            let old = slot
            slot = nil
            return old
        }
        guard let session else { return }
        queue.async { [self] in
            session.sink?.close()
            session.sink = nil
            do {
                let base = try openRecoveryDirectory()
                defer { Darwin.close(base) }
                _ = removeRegularSpool(at: session.url, in: base)
            } catch {
                if !Self.isMissingFileError(error) {
                    let name = session.url.lastPathComponent
                    let detail = error.localizedDescription
                    Log.audio.error(
                        "Failed to remove completed recording backup \(name, privacy: .public): \(detail, privacy: .public)"
                    )
                }
            }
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
}

/// Directory-relative access for recording backup cleanup, claiming and quarantine.
nonisolated extension RecordingRecovery {
    func claimedSpoolName(at url: URL) -> String? {
        let target = url.standardizedFileURL
        guard target.deletingLastPathComponent().standardizedFileURL == baseDirectory.standardizedFileURL,
              Self.isClaimedFileName(target.lastPathComponent)
        else { return nil }
        return target.lastPathComponent
    }

    func openRecoveryDirectory() throws -> Int32 {
        let descriptor = Darwin.open(baseDirectory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Self.fileSystemError() }
        return descriptor
    }

    /// The directory stream owns a duplicate, leaving the caller's descriptor
    /// available for relative stat, rename and unlink operations.
    func forEachDirectoryEntry(in directory: Int32, _ visit: (String) -> Void) throws {
        let scan = Darwin.dup(directory)
        guard scan >= 0 else { throw Self.fileSystemError() }
        guard let entries = Darwin.fdopendir(scan) else {
            let error = Self.fileSystemError()
            Darwin.close(scan)
            throw error
        }
        defer { Darwin.closedir(entries) }
        while true {
            errno = 0
            guard let entry = Darwin.readdir(entries) else {
                if errno != 0 {
                    throw Self.fileSystemError()
                }
                return
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                bytes.bindMemory(to: CChar.self).baseAddress.flatMap { String(validatingCString: $0) }
            }
            if let name {
                visit(name)
            }
        }
    }

    func removeRegularSpool(at url: URL, in base: Int32, using remove: (@Sendable (URL) throws -> Void)? = nil) -> Bool {
        let name = url.lastPathComponent
        do {
            var info = stat()
            guard Darwin.fstatat(base, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.fileSystemError() }
            guard info.st_mode & S_IFMT == S_IFREG else {
                Log.audio.error("Refusing to remove a non-regular recovery spool \(name, privacy: .public)")
                return false
            }
            guard let remove else { return unlinkRecoveryEntry(name, in: base) }
            try remove(url)
            return true
        } catch {
            if Self.isMissingFileError(error) {
                return true
            }
            Log.audio
                .error("Failed to remove recovery spool \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// No flags: unlink a link itself, and refuse directories even if the
    /// entry changed after inspection.
    @discardableResult
    func unlinkRecoveryEntry(_ name: String, in directory: Int32) -> Bool {
        if Darwin.unlinkat(directory, name, 0) == 0 {
            return true
        }
        let code = errno
        guard code != ENOENT else { return true }
        let detail = String(cString: strerror(code))
        Log.audio.error("Could not remove recovery file \(name, privacy: .public): \(detail, privacy: .public)")
        return false
    }

    static func fileSystemError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    static func isMissingFileError(_ error: any Error) -> Bool {
        if let cocoaError = error as? CocoaError, cocoaError.code == .fileNoSuchFile {
            return true
        }
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
    }
}
