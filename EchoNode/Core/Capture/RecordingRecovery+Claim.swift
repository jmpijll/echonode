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

    /// Active (unclaimed) spool files currently in `baseDirectory`, oldest-first.
    var activeSpoolURLs: [URL] {
        matchingURLsOldestFirst(matching: Self.isActiveSpoolFileName)
    }

    /// Phase 1 (synchronous at launch, before hotkeys start): drains queued
    /// writer work, atomically promotes active orphaned spools (`recovery.raw`
    /// and `recovery-<UUID>.raw`) to unique `recovery-claimed-<UUID>.raw`
    /// filenames, and collects every claimed spool oldest-first without reading
    /// PCM sample bytes into memory.
    func claimPendingSpoolReferences() -> PendingClaimBatch {
        // Anything already queued must land before any file is moved or listed.
        queue.sync {}
        let promotionErrors = promoteActiveSpools()
        let references = matchingURLsOldestFirst(matching: Self.isClaimedFileName).map {
            ClaimedSpoolReference(id: $0.lastPathComponent, url: $0)
        }
        return PendingClaimBatch(references: references, promotionErrors: promotionErrors)
    }

    /// Phase 2 (called lazily off the main actor, one spool at a time):
    /// validates and reads PCM samples for a single claimed spool reference.
    /// Short, truncated, or oversized spools are removed immediately; permanently
    /// invalid spools (symlinks or non-regular files) are quarantined right away,
    /// while transient read errors count toward the 3-attempt retry budget.
    func readClaimedSpool(_ reference: ClaimedSpoolReference) -> ClaimResult {
        let result = readClaimedFile(at: reference.url)
        switch result {
        case .tooShort, .truncated, .oversized:
            _ = removeFile(at: reference.url)
            removeMetadata(for: reference.url)
        case let .unreadable(reason):
            if Self.isPermanentUnreadableReason(reason) {
                quarantineClaimedRecording(at: reference.url, reason: reason)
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
        let target = url.standardizedFileURL
        let parent = target.deletingLastPathComponent().standardizedFileURL
        guard parent == baseDirectory.standardizedFileURL, Self.isClaimedFileName(target.lastPathComponent) else {
            return false
        }
        let removed = removeFile(at: target)
        if removed {
            removeMetadata(for: target)
        }
        return removed
    }

    private func promoteActiveSpools() -> [String] {
        let fileManager = FileManager.default
        var failures: [String] = []
        for source in activeSpoolURLs {
            let uniqueName = "\(Self.claimedPrefix)\(UUID().uuidString)\(Self.spoolSuffix)"
            let destination = baseDirectory.appending(path: uniqueName, directoryHint: .notDirectory)
            do {
                try fileManager.moveItem(at: source, to: destination)
            } catch {
                if Self.isMissingFileError(error) {
                    continue
                }
                Log.audio.error("Could not claim orphaned recording spool: \(error.localizedDescription, privacy: .public)")
                failures.append(error.localizedDescription)
            }
        }
        return failures
    }

    private func matchingURLsOldestFirst(matching predicate: (String) -> Bool) -> [URL] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: baseDirectory.path)) ?? [])
            .filter(predicate)
        let dated: [(url: URL, modified: Date)] = names.map { name in
            let url = baseDirectory.appending(path: name, directoryHint: .notDirectory)
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
            return (url, modified)
        }
        return dated.sorted { lhs, rhs in
            if lhs.modified != rhs.modified {
                return lhs.modified < rhs.modified
            }
            return lhs.url.lastPathComponent < rhs.url.lastPathComponent
        }.map(\.url)
    }

    /// Opens the claimed file once with `O_RDONLY | O_NOFOLLOW`, validates type
    /// and size via `fstat` on that descriptor, and reads at most
    /// `maxRecoveryBytes + 1` bytes from the same descriptor (no TOCTOU race).
    private func readClaimedFile(at url: URL) -> ClaimResult {
        switch openValidatedDescriptor(at: url) {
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

    private func openValidatedDescriptor(at url: URL) -> DescriptorResult {
        // `O_NONBLOCK` ensures a FIFO at the claimed path cannot hang launch
        // before `fstat` rejects non-regular files.
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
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

    func removeFile(at url: URL) -> Bool {
        do {
            try removeClaimedFile(url)
            return true
        } catch {
            if Self.isMissingFileError(error) {
                return true
            }
            let name = url.lastPathComponent
            Log.audio
                .error("Failed to remove claimed recovery spool \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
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
