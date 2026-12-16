import Darwin
import Foundation

/// Durable two-phase claim and bounded TOCTOU-safe validation for orphaned recovery spools.
nonisolated extension RecordingRecovery {
    static let legacySpoolFileName = "recovery.raw"
    static let legacyClaimedFileName = "recovery-claimed.raw"
    private static let activeSpoolPrefix = "recovery-"
    private static let claimedPrefix = "recovery-claimed-"
    private static let spoolSuffix = ".raw"

    /// Lightweight reference to a claimed spool file on disk, produced
    /// synchronously at launch without reading PCM samples into memory.
    struct ClaimedSpoolReference: Sendable, Equatable, Hashable {
        let id: String
        let url: URL
    }

    /// Outcome of synchronous Phase 1 launch claiming: lightweight references
    /// to every claimed spool oldest-first, plus any promotion error messages.
    struct PendingClaimBatch: Sendable {
        let references: [ClaimedSpoolReference]
        let promotionErrors: [String]
    }

    /// An orphaned recording moved to a unique claimed path so it remains
    /// durable on disk until recovery explicitly finishes and calls `acknowledge()`.
    struct ClaimedRecording: Sendable {
        /// Stable identifier derived from the unique claimed filename, persisted
        /// on `DictationHistoryEntry.recoveryID` to prevent duplicate entries if
        /// the app crashes or fails to unlink between History save and acknowledge.
        let id: String
        let samples: [Float]
        let url: URL
        private let onAcknowledge: @Sendable () -> Bool

        init(id: String, samples: [Float], url: URL, acknowledge: @escaping @Sendable () -> Bool) {
            self.id = id
            self.samples = samples
            self.url = url
            onAcknowledge = acknowledge
        }

        /// Removes the durable claimed spool file after recovery finishes
        /// durably. Returns `true` if the file was removed (or was already absent).
        @discardableResult
        func acknowledge() -> Bool {
            onAcknowledge()
        }
    }

    /// Typed diagnostic for claiming an orphaned recovery spool.
    enum ClaimResult: Sendable {
        case none
        case claimed(ClaimedRecording)
        case tooShort(sampleCount: Int)
        case truncated(byteCount: Int)
        case oversized(byteCount: Int, maxBytes: Int)
        case unreadable(String)

        var recording: ClaimedRecording? {
            if case let .claimed(recording) = self {
                return recording
            }
            return nil
        }
    }

    static func makeActiveSpoolFileName(id: UUID = UUID()) -> String {
        "\(activeSpoolPrefix)\(id.uuidString)\(spoolSuffix)"
    }

    static func isClaimedFileName(_ name: String) -> Bool {
        if name == legacyClaimedFileName {
            return true
        }
        return name.hasPrefix(claimedPrefix) && name.hasSuffix(spoolSuffix)
            && name.count > claimedPrefix.count + spoolSuffix.count
    }

    static func isActiveSpoolFileName(_ name: String) -> Bool {
        if name == legacySpoolFileName {
            return true
        }
        guard !isClaimedFileName(name) else { return false }
        return name.hasPrefix(activeSpoolPrefix) && name.hasSuffix(spoolSuffix)
            && name.count > activeSpoolPrefix.count + spoolSuffix.count
    }

    #if DEBUG
        /// Active (unclaimed) spool files currently in `baseDirectory`, oldest-first.
        var activeSpoolURLs: [URL] {
            guard let base = try? openRecoveryDirectory() else { return [] }
            defer { Darwin.close(base) }
            return ((try? spoolFiles(in: base)) ?? []).filter { Self.isActiveSpoolFileName($0.name) }
                .map { baseDirectory.appending(path: $0.name, directoryHint: .notDirectory) }
        }
    #endif

    /// Phase 1 (synchronous at launch, before hotkeys start): drains queued
    /// writer work, atomically promotes active orphaned spools (`recovery.raw`
    /// and `recovery-<UUID>.raw`) to unique `recovery-claimed-<UUID>.raw`
    /// filenames, and collects every claimed spool oldest-first without reading
    /// PCM sample bytes into memory.
    func claimPendingSpoolReferences() -> PendingClaimBatch {
        // Anything already queued must land before any file is moved or listed.
        queue.sync {}
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            return try claimSpools(in: base)
        } catch {
            guard !Self.isMissingFileError(error) else { return PendingClaimBatch(references: [], promotionErrors: []) }
            let detail = error.localizedDescription
            Log.audio.error("Skipping launch recovery: could not safely list the recovery directory: \(detail, privacy: .public)")
            return PendingClaimBatch(references: [], promotionErrors: [detail])
        }
    }

    /// Phase 2 (called lazily off the main actor, one spool at a time):
    /// validates and reads PCM samples for a single claimed spool reference.
    /// Short, truncated, or oversized spools are removed immediately; permanently
    /// invalid spools (symlinks or non-regular files) are quarantined right away,
    /// while transient read errors count toward the 3-attempt retry budget.
    func readClaimedSpool(_ reference: ClaimedSpoolReference) -> ClaimResult {
        guard let name = claimedSpoolName(at: reference.url) else { return .none }
        let base: Int32
        do {
            base = try openRecoveryDirectory()
        } catch {
            if Self.isMissingFileError(error) {
                return .none
            }
            let detail = error.localizedDescription
            Log.audio.error("Could not safely open the recovery directory to read a spool: \(detail, privacy: .public)")
            return .unreadable(detail)
        }
        defer { Darwin.close(base) }
        let result = readClaimedFile(at: reference.url, named: name, in: base)
        switch result {
        case .tooShort, .truncated, .oversized:
            if removeRegularSpool(at: reference.url, in: base, using: removeClaimedFile) {
                removeMetadata(forName: name, in: base)
            }
        case let .unreadable(reason):
            if Self.isPermanentUnreadableReason(reason) {
                _ = quarantineClaimedSpool(name, in: base, reason: reason)
            } else {
                recordFailure(for: reference, reason: reason)
            }
        case .claimed, .none:
            break
        }
        return result
    }

    private static func isPermanentUnreadableReason(_ reason: String) -> Bool {
        reason == "Symbolic link" || reason == "Not a regular file"
    }

    #if DEBUG
        /// Test convenience: synchronously claims and reads every pending spool.
        func claimOrphanedRecordings() -> [ClaimedRecording] {
            claimOrphanedRecordingsResult().compactMap(\.recording)
        }

        /// Test convenience: synchronously claims and reads every pending spool,
        /// returning typed diagnostics for each promotion failure or spool.
        func claimOrphanedRecordingsResult() -> [ClaimResult] {
            let batch = claimPendingSpoolReferences()
            var results: [ClaimResult] = batch.promotionErrors.map { .unreadable($0) }
            for reference in batch.references {
                let result = readClaimedSpool(reference)
                if case .none = result {
                    continue
                }
                results.append(result)
            }
            return results
        }

        /// Test convenience: synchronously claims and reads the oldest spool.
        func claimOrphanedRecording() -> ClaimedRecording? {
            claimOrphanedRecordings().first
        }

        /// Test convenience: returns the first claim diagnostic, or `.none`.
        func claimOrphanedRecordingResult() -> ClaimResult {
            claimOrphanedRecordingsResult().first ?? .none
        }
    #endif

    /// Unlinks a specific claimed recovery file and its sidecar metadata once
    /// recovery completes durably or is explicitly discarded.
    @discardableResult
    func acknowledgeClaimedRecording(at url: URL) -> Bool {
        guard let name = claimedSpoolName(at: url) else { return false }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            guard removeRegularSpool(at: url, in: base, using: removeClaimedFile) else { return false }
            removeMetadata(forName: name, in: base)
            return true
        } catch {
            if Self.isMissingFileError(error) {
                return true
            }
            let detail = error.localizedDescription
            Log.audio.error("Could not safely open the recovery directory to acknowledge a spool: \(detail, privacy: .public)")
            return false
        }
    }

    private struct SpoolFile {
        var name: String
        let modified: Date
    }

    private func claimSpools(in base: Int32) throws -> PendingClaimBatch {
        var claimed: [SpoolFile] = []
        var failures: [String] = []
        for var spool in try spoolFiles(in: base) {
            if Self.isClaimedFileName(spool.name) {
                claimed.append(spool)
                continue
            }
            let uniqueName = "\(Self.claimedPrefix)\(UUID().uuidString)\(Self.spoolSuffix)"
            if Darwin.renameatx_np(base, spool.name, base, uniqueName, UInt32(RENAME_EXCL)) == 0 {
                spool.name = uniqueName
                claimed.append(spool)
            } else if errno != ENOENT {
                let detail = Self.fileSystemError().localizedDescription
                Log.audio.error("Could not claim orphaned recording spool: \(detail, privacy: .public)")
                failures.append(detail)
            }
        }
        let references = claimed.sorted(by: Self.oldestFirst).map { spool in
            ClaimedSpoolReference(id: spool.name, url: baseDirectory.appending(path: spool.name, directoryHint: .notDirectory))
        }
        return PendingClaimBatch(references: references, promotionErrors: failures)
    }

    private func spoolFiles(in base: Int32) throws -> [SpoolFile] {
        var files: [SpoolFile] = []
        try forEachDirectoryEntry(in: base) { name in
            guard Self.isActiveSpoolFileName(name) || Self.isClaimedFileName(name) else { return }
            var info = stat()
            let modified = Darwin.fstatat(base, name, &info, AT_SYMLINK_NOFOLLOW) == 0
                ? Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
                : .distantPast
            files.append(SpoolFile(name: name, modified: modified))
        }
        return files.sorted(by: Self.oldestFirst)
    }

    private static func oldestFirst(_ lhs: SpoolFile, _ rhs: SpoolFile) -> Bool {
        lhs.modified == rhs.modified ? lhs.name < rhs.name : lhs.modified < rhs.modified
    }

    /// Opens the claimed file once with `O_RDONLY | O_NOFOLLOW`, validates type
    /// and size via `fstat` on that descriptor, and reads at most
    /// `maxRecoveryBytes + 1` bytes from the same descriptor (no TOCTOU race).
    private func readClaimedFile(at url: URL, named name: String, in base: Int32) -> ClaimResult {
        switch openValidatedDescriptor(named: name, in: base) {
        case let .failure(result):
            return result
        case let .success(fd, size):
            defer { Darwin.close(fd) }
            switch readBoundedBytes(from: fd, expectedSize: size) {
            case let .failure(result):
                return result
            case let .success(data):
                if let invalid = validateByteCount(data.count) {
                    return invalid
                }
                var samples = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
                _ = samples.withUnsafeMutableBytes { destination in
                    data.copyBytes(to: destination)
                }
                let id = url.lastPathComponent
                Log.audio.info("Claimed an orphaned recording from a previous session: \(samples.count, privacy: .public) samples")
                return .claimed(
                    ClaimedRecording(id: id, samples: samples, url: url) { [self] in
                        acknowledgeClaimedRecording(at: url)
                    }
                )
            }
        }
    }

    private enum DescriptorResult {
        case success(fd: Int32, size: Int)
        case failure(ClaimResult)
    }

    private func openValidatedDescriptor(named name: String, in base: Int32) -> DescriptorResult {
        // `O_NONBLOCK` ensures a FIFO at the claimed path cannot hang launch
        // before `fstat` rejects non-regular files.
        let fd = Darwin.openat(base, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            return .failure(openErrorResult(code: errno))
        }
        var statInfo = stat()
        guard Darwin.fstat(fd, &statInfo) == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(fd)
            Log.audio.error("Could not inspect claimed recording spool: \(message, privacy: .public)")
            return .failure(.unreadable(message))
        }
        guard (statInfo.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            Log.audio.error("Claimed recording spool is not a regular file; skipping recovery")
            return .failure(.unreadable("Not a regular file"))
        }
        guard statInfo.st_size >= 0 else {
            Darwin.close(fd)
            Log.audio.error("Could not determine claimed recording spool size")
            return .failure(.unreadable("Invalid file size"))
        }
        if statInfo.st_size > Int64(maxRecoveryBytes) {
            let reported = Int(min(statInfo.st_size, Int64(Int.max)))
            Darwin.close(fd)
            Log.audio.error(
                "Discarding oversized recovery spool (\(reported, privacy: .public) bytes > \(self.maxRecoveryBytes, privacy: .public))"
            )
            return .failure(.oversized(byteCount: reported, maxBytes: maxRecoveryBytes))
        }
        return .success(fd: fd, size: Int(statInfo.st_size))
    }

    private func openErrorResult(code: Int32) -> ClaimResult {
        if code == ENOENT {
            return .none
        }
        if code == ELOOP {
            Log.audio.error("Claimed recording spool is a symbolic link; skipping recovery")
            return .unreadable("Symbolic link")
        }
        let message = String(cString: strerror(code))
        Log.audio.error("Could not open claimed recording spool: \(message, privacy: .public)")
        return .unreadable(message)
    }

    private enum ReadResult {
        case success(Data)
        case failure(ClaimResult)
    }

    private func readBoundedBytes(from fd: Int32, expectedSize: Int) -> ReadResult {
        let readLimit = maxRecoveryBytes < Int.max ? maxRecoveryBytes + 1 : Int.max
        var data = Data(capacity: min(expectedSize, maxRecoveryBytes))
        var chunk = [UInt8](repeating: 0, count: 65536)
        while data.count < readLimit {
            let toRead = min(chunk.count, readLimit - data.count)
            let count = chunk.withUnsafeMutableBytes { buffer in
                Darwin.read(fd, buffer.baseAddress, toRead)
            }
            if count > 0 {
                data.append(chunk, count: count)
            } else if count == 0 {
                return .success(data)
            } else if errno == EINTR {
                continue
            } else {
                let message = String(cString: strerror(errno))
                Log.audio.error("Could not read claimed recording spool: \(message, privacy: .public)")
                return .failure(.unreadable(message))
            }
        }
        return .success(data)
    }

    private func validateByteCount(_ byteCount: Int) -> ClaimResult? {
        if byteCount > maxRecoveryBytes {
            Log.audio.error(
                "Discarding oversized recovery spool (\(byteCount, privacy: .public) bytes > \(self.maxRecoveryBytes, privacy: .public))"
            )
            return .oversized(byteCount: byteCount, maxBytes: maxRecoveryBytes)
        }
        let sampleSize = MemoryLayout<Float>.size
        guard byteCount % sampleSize == 0 else {
            Log.audio.error("Discarding truncated recovery spool with misaligned byte count (\(byteCount, privacy: .public) bytes)")
            return .truncated(byteCount: byteCount)
        }
        let sampleCount = byteCount / sampleSize
        guard sampleCount >= SpeechTrimming.minimumTranscribableSamples else {
            Log.audio.info("Discarding short recovery spool (\(sampleCount, privacy: .public) samples)")
            return .tooShort(sampleCount: sampleCount)
        }
        return nil
    }
}
