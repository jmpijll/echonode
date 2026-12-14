import Darwin
import Foundation

/// Durable two-phase claim and bounded TOCTOU-safe validation for orphaned recovery spools.
nonisolated extension RecordingRecovery {
    static let legacySpoolFileName = "recovery.raw"
    static let legacyClaimedFileName = "recovery-claimed.raw"
    private static let activeSpoolPrefix = "recovery-"
    private static let claimedPrefix = "recovery-claimed-"
    private static let spoolSuffix = ".raw"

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

    /// Synchronous by design: atomically promotes every orphaned active spool
    /// (`recovery.raw` and `recovery-<UUID>.raw`) into its own unique
    /// `recovery-claimed-<UUID>.raw` file AND collects any already-claimed
    /// spools from earlier interrupted launches, ordered oldest-first.
    func claimOrphanedRecordings() -> [ClaimedRecording] {
        claimOrphanedRecordingsResult().compactMap(\.recording)
    }

    /// Same multi-spool durable claim as `claimOrphanedRecordings()`, returning
    /// typed diagnostics for every discovered claimed/orphaned spool file.
    func claimOrphanedRecordingsResult() -> [ClaimResult] {
        // Anything already queued must land before any file is moved or read.
        queue.sync {}
        var results = promoteActiveSpools()
        for url in matchingURLsOldestFirst(matching: Self.isClaimedFileName) {
            let result = readClaimedFile(at: url)
            switch result {
            case .tooShort, .truncated, .oversized:
                _ = removeFile(at: url)
                results.append(result)
            case .claimed, .unreadable:
                results.append(result)
            case .none:
                break
            }
        }
        return results
    }

    /// Convenience wrapper returning the oldest claimed recording, if any.
    func claimOrphanedRecording() -> ClaimedRecording? {
        claimOrphanedRecordings().first
    }

    /// Convenience wrapper returning the first claim diagnostic, or `.none`.
    func claimOrphanedRecordingResult() -> ClaimResult {
        claimOrphanedRecordingsResult().first ?? .none
    }

    /// Unlinks a specific claimed recovery file once recovery completes durably.
    @discardableResult
    func acknowledgeClaimedRecording(at url: URL) -> Bool {
        let target = url.standardizedFileURL
        let parent = target.deletingLastPathComponent().standardizedFileURL
        guard parent == baseDirectory.standardizedFileURL, Self.isClaimedFileName(target.lastPathComponent) else {
            return false
        }
        return removeFile(at: target)
    }

    private func promoteActiveSpools() -> [ClaimResult] {
        let fileManager = FileManager.default
        var failures: [ClaimResult] = []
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
                failures.append(.unreadable(error.localizedDescription))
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
        case let .success(opened):
            defer { Darwin.close(opened.fd) }
            switch readBoundedBytes(from: opened.fd, expectedSize: opened.size) {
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

    private func removeFile(at url: URL) -> Bool {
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

    private static func isMissingFileError(_ error: any Error) -> Bool {
        if let cocoaError = error as? CocoaError, cocoaError.code == .fileNoSuchFile {
            return true
        }
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
    }
}
