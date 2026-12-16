import Darwin
import Foundation

/// Per-spool retry bookkeeping, volatile-announcement tracking, and quarantine
/// for claimed recovery spools so damaged or repeatedly failing spools stop
/// retrying across launches.
nonisolated extension RecordingRecovery {
    private static let metadataSuffix = ".meta.json"

    struct ClaimedSpoolMetadata: Codable, Sendable, Equatable {
        var failureCount: Int = 0
        var volatileRecoveryAnnounced: Bool = false
    }

    /// Sidecar metadata path sitting beside a claimed `.raw` spool in
    /// `baseDirectory`. Because its suffix is `.meta.json` (not `.raw`), it is
    /// never matched as an active or claimed spool.
    func metadataURL(for spoolURL: URL) -> URL {
        baseDirectory.appending(path: spoolURL.lastPathComponent + Self.metadataSuffix, directoryHint: .notDirectory)
    }

    func metadata(for reference: ClaimedSpoolReference) -> ClaimedSpoolMetadata {
        readMetadata(for: reference.url)
    }

    func failureCount(for reference: ClaimedSpoolReference) -> Int {
        readMetadata(for: reference.url).failureCount
    }

    /// Increments and persists the failed-transcription count for `reference`
    /// and returns the updated attempt count.
    @discardableResult
    func recordFailure(for reference: ClaimedSpoolReference) -> Int {
        var meta = readMetadata(for: reference.url)
        meta.failureCount += 1
        writeMetadata(meta, for: reference.url)
        return meta.failureCount
    }

    func isVolatileRecoveryAnnounced(for reference: ClaimedSpoolReference) -> Bool {
        readMetadata(for: reference.url).volatileRecoveryAnnounced
    }

    func markVolatileRecoveryAnnounced(for reference: ClaimedSpoolReference) {
        var meta = readMetadata(for: reference.url)
        meta.volatileRecoveryAnnounced = true
        writeMetadata(meta, for: reference.url)
    }

    /// Moves a claimed spool into `QuarantinedRecovery/` (without following
    /// symlinks or opening FIFOs) and clears its retry sidecar so launch
    /// recovery never loops on it again. Falls back to unlinking if moving
    /// fails.
    @discardableResult
    func quarantineClaimedRecording(at url: URL, reason: String) -> Bool {
        let target = url.standardizedFileURL
        let parent = target.deletingLastPathComponent().standardizedFileURL
        guard parent == baseDirectory.standardizedFileURL, Self.isClaimedFileName(target.lastPathComponent) else {
            return false
        }
        removeMetadata(for: target)

        let name = target.lastPathComponent
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            if Darwin.mkdirat(base, Self.quarantineDirectoryName, 0o700) != 0, errno != EEXIST {
                throw Self.fileSystemError()
            }
            let quarantine = try openQuarantineDirectory(in: base)
            defer { Darwin.close(quarantine) }
            try moveToQuarantine(name, from: base, to: quarantine)
            let dir = Self.quarantineDirectoryName
            Log.audio.error(
                "Quarantined recovery spool \(name, privacy: .public) to \(dir, privacy: .public): \(reason, privacy: .public)"
            )
            return true
        } catch {
            if Self.isMissingFileError(error) {
                return true
            }
            let detail = error.localizedDescription
            Log.audio.error(
                "Could not quarantine recovery spool \(name, privacy: .public): \(detail, privacy: .public); removing instead"
            )
            return removeFile(at: target)
        }
    }

    /// The last audio write starts the seven days, so a quarantine rename does
    /// not extend retention. Still-retryable spools live outside this directory.
    @concurrent
    func purgeExpiredQuarantinedRecordings(now: Date = .now) async {
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            let quarantine = try openQuarantineDirectory(in: base)
            guard let entries = Darwin.fdopendir(quarantine) else {
                let error = Self.fileSystemError()
                Darwin.close(quarantine)
                throw error
            }
            defer { Darwin.closedir(entries) }
            try purgeQuarantine(entries, in: quarantine, olderThan: now.addingTimeInterval(-RecordingFiles.retention))
        } catch {
            if !Self.isMissingFileError(error) {
                Log.audio.error("Could not sweep quarantined recovery audio: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func purgeQuarantine(_ entries: UnsafeMutablePointer<DIR>, in directory: Int32, olderThan cutoff: Date) throws {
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
            guard let name, Self.isQuarantinedSpoolName(name) else { continue }
            purgeQuarantinedSpool(name, in: directory, olderThan: cutoff)
        }
    }

    private func purgeQuarantinedSpool(_ name: String, in directory: Int32, olderThan cutoff: Date) {
        // Inspect the entry itself. unlinkat with no flags never follows a link
        // or recursively removes a directory, even if the entry is replaced.
        var info = stat()
        guard Darwin.fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            logQuarantinePurgeFailure(name, code: errno)
            return
        }
        let modified = Date(
            timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        )
        guard info.st_mode & S_IFMT != S_IFDIR, modified < cutoff else { return }
        if Darwin.unlinkat(directory, name, 0) != 0 {
            logQuarantinePurgeFailure(name, code: errno)
        }
    }

    private func logQuarantinePurgeFailure(_ name: String, code: Int32) {
        guard code != ENOENT else { return }
        let detail = String(cString: strerror(code))
        Log.audio.error("Could not purge quarantined spool \(name, privacy: .public): \(detail, privacy: .public)")
    }

    private static func isQuarantinedSpoolName(_ name: String) -> Bool {
        if isClaimedFileName(name) {
            return true
        }
        // Older versions also prepend a UUID when a quarantined name collides.
        let prefix = name.prefix(37)
        return prefix.last == "-" && UUID(uuidString: String(prefix.dropLast())) != nil
            && isClaimedFileName(String(name.dropFirst(37)))
    }

    func removeMetadata(for spoolURL: URL) {
        let url = metadataURL(for: spoolURL)
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            if !Self.isMissingFileError(error) {
                let name = url.lastPathComponent
                let detail = error.localizedDescription
                Log.audio.error(
                    "Failed to remove recovery metadata \(name, privacy: .public): \(detail, privacy: .public)"
                )
            }
        }
    }

    private static let maxMetadataBytes = 65536

    private func readMetadata(for spoolURL: URL) -> ClaimedSpoolMetadata {
        let url = metadataURL(for: spoolURL)
        guard let data = readHardenedMetadataBytes(at: url) else {
            return ClaimedSpoolMetadata()
        }
        do {
            return try JSONDecoder().decode(ClaimedSpoolMetadata.self, from: data)
        } catch {
            let name = url.lastPathComponent
            let detail = error.localizedDescription
            Log.audio.warning(
                "Could not decode recovery metadata \(name, privacy: .public): \(detail, privacy: .public)"
            )
            return ClaimedSpoolMetadata()
        }
    }

    private func readHardenedMetadataBytes(at url: URL) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno != ENOENT {
                let name = url.lastPathComponent
                let detail = String(cString: strerror(errno))
                Log.audio.warning("Could not open recovery metadata \(name, privacy: .public): \(detail, privacy: .public)")
            }
            return nil
        }
        defer { Darwin.close(fd) }
        var statInfo = stat()
        guard Darwin.fstat(fd, &statInfo) == 0,
              (statInfo.st_mode & S_IFMT) == S_IFREG,
              statInfo.st_size >= 0,
              statInfo.st_size <= Int64(Self.maxMetadataBytes)
        else {
            Log.audio.warning("Ignoring invalid recovery metadata file \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        var data = Data(capacity: Int(statInfo.st_size))
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.count <= Self.maxMetadataBytes {
            let toRead = min(chunk.count, Self.maxMetadataBytes + 1 - data.count)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, toRead) }
            if count > 0 {
                data.append(chunk, count: count)
            } else if count == 0 {
                return data
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        return nil
    }

    private func writeMetadata(_ metadata: ClaimedSpoolMetadata, for spoolURL: URL) {
        let url = metadataURL(for: spoolURL)
        do {
            let data = try JSONEncoder().encode(metadata)
            try data.write(to: url, options: .atomic)
        } catch {
            let name = url.lastPathComponent
            let detail = error.localizedDescription
            Log.audio.error(
                "Could not write recovery metadata \(name, privacy: .public): \(detail, privacy: .public)"
            )
        }
    }

    private func openRecoveryDirectory() throws -> Int32 {
        let descriptor = Darwin.open(baseDirectory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Self.fileSystemError() }
        return descriptor
    }

    private func openQuarantineDirectory(in base: Int32) throws -> Int32 {
        let descriptor = Darwin.openat(base, Self.quarantineDirectoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Self.fileSystemError() }
        return descriptor
    }

    private func moveToQuarantine(_ name: String, from base: Int32, to quarantine: Int32) throws {
        var destination = name
        if Darwin.renameatx_np(base, name, quarantine, destination, UInt32(RENAME_EXCL)) != 0 {
            guard errno == EEXIST else { throw Self.fileSystemError() }
            destination = "\(UUID().uuidString)-\(name)"
            guard Darwin.renameatx_np(base, name, quarantine, destination, UInt32(RENAME_EXCL)) == 0 else {
                throw Self.fileSystemError()
            }
        }
        // An older spool may just have exhausted its retries. Expire it now,
        // rather than waiting for the next sweep.
        purgeQuarantinedSpool(destination, in: quarantine, olderThan: Date.now.addingTimeInterval(-RecordingFiles.retention))
    }

    private static func fileSystemError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}
