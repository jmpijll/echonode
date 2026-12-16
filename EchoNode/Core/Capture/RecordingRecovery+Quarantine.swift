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

    /// Await this before processing another spool. The retry update and any
    /// quarantine run together off the main actor.
    @concurrent
    func recordFailedTranscription(for reference: ClaimedSpoolReference, reason: String) async -> Bool {
        guard let attempts = recordFailure(for: reference, reason: reason) else { return true }
        return attempts >= Self.maxRetryAttempts
    }

    /// Accounts for a failed read or transcription, using one validated base
    /// directory for the sidecar and the quarantine decision.
    @discardableResult
    func recordFailure(for reference: ClaimedSpoolReference, reason: String) -> Int? {
        guard let name = claimedSpoolName(at: reference.url) else { return nil }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            let sidecar = name + Self.metadataSuffix
            var meta = readMetadata(named: sidecar, in: base)
            if meta.failureCount < Self.maxRetryAttempts {
                meta.failureCount += 1
            }
            writeMetadata(meta, named: sidecar, in: base)
            let attempts = meta.failureCount
            if attempts >= Self.maxRetryAttempts {
                _ = quarantineClaimedSpool(name, in: base, reason: reason)
            } else {
                let maxAttempts = Self.maxRetryAttempts
                Log.audio.warning(
                    "Recovery attempt \(attempts, privacy: .public)/\(maxAttempts, privacy: .public) failed: \(reason, privacy: .public)"
                )
            }
            return attempts
        } catch {
            Log.audio.error("Could not record a recovery failure: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func isVolatileRecoveryAnnounced(for reference: ClaimedSpoolReference) -> Bool {
        readMetadata(for: reference.url).volatileRecoveryAnnounced
    }

    func markVolatileRecoveryAnnounced(for reference: ClaimedSpoolReference) {
        guard let name = claimedSpoolName(at: reference.url) else { return }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            let sidecar = name + Self.metadataSuffix
            var meta = readMetadata(named: sidecar, in: base)
            meta.volatileRecoveryAnnounced = true
            writeMetadata(meta, named: sidecar, in: base)
        } catch {
            Log.audio.error("Could not record volatile recovery: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Moves a claimed spool into `QuarantinedRecovery/` (without following
    /// symlinks or opening FIFOs) and clears its retry sidecar so launch
    /// recovery never loops on it again. Falls back to unlinking if moving
    /// fails.
    @discardableResult
    func quarantineClaimedRecording(at url: URL, reason: String) -> Bool {
        guard let name = claimedSpoolName(at: url) else { return false }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            return quarantineClaimedSpool(name, in: base, reason: reason)
        } catch {
            Log.audio.error("Could not open recovery directory for quarantine: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func claimedSpoolName(at url: URL) -> String? {
        let target = url.standardizedFileURL
        guard target.deletingLastPathComponent().standardizedFileURL == baseDirectory.standardizedFileURL,
              Self.isClaimedFileName(target.lastPathComponent)
        else { return nil }
        return target.lastPathComponent
    }

    private func quarantineClaimedSpool(_ name: String, in base: Int32, reason: String) -> Bool {
        let sidecar = name + Self.metadataSuffix
        do {
            var info = stat()
            guard Darwin.fstatat(base, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.fileSystemError() }
            guard info.st_mode & S_IFMT != S_IFDIR else {
                Log.audio.error("Refusing to quarantine a directory named \(name, privacy: .public)")
                return false
            }
            if Darwin.mkdirat(base, Self.quarantineDirectoryName, 0o700) != 0, errno != EEXIST {
                throw Self.fileSystemError()
            }
            let quarantine = try openQuarantineDirectory(in: base)
            defer { Darwin.close(quarantine) }
            try moveToQuarantine(name, from: base, to: quarantine)
            unlinkRecoveryEntry(sidecar, in: base)
            let dir = Self.quarantineDirectoryName
            Log.audio.error(
                "Quarantined recovery spool \(name, privacy: .public) to \(dir, privacy: .public): \(reason, privacy: .public)"
            )
            return true
        } catch {
            if !Self.isMissingFileError(error) {
                let detail = error.localizedDescription
                Log.audio.error(
                    "Could not quarantine recovery spool \(name, privacy: .public): \(detail, privacy: .public); removing instead"
                )
            }
            guard unlinkRecoveryEntry(name, in: base) else { return false }
            unlinkRecoveryEntry(sidecar, in: base)
            return true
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
            try purgeQuarantine(entries, in: quarantine, retaining: retentionWindow(now: now))
        } catch {
            if !Self.isMissingFileError(error) {
                Log.audio.error("Could not sweep quarantined recovery audio: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func purgeQuarantine(_ entries: UnsafeMutablePointer<DIR>, in directory: Int32, retaining window: ClosedRange<Date>) throws {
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
            purgeQuarantinedSpool(name, in: directory, retaining: window)
        }
    }

    private func retentionWindow(now: Date) -> ClosedRange<Date> {
        now.addingTimeInterval(-RecordingFiles.retention) ... now.addingTimeInterval(RecordingFiles.futureTolerance)
    }

    private func purgeQuarantinedSpool(_ name: String, in directory: Int32, retaining window: ClosedRange<Date>) {
        // Inspect a symbolic link's own timestamp.
        var info = stat()
        guard Darwin.fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            let code = errno
            if code != ENOENT {
                let detail = String(cString: strerror(code))
                Log.audio.error("Could not inspect quarantined spool \(name, privacy: .public): \(detail, privacy: .public)")
            }
            return
        }
        let modified = Date(
            timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        )
        guard info.st_mode & S_IFMT != S_IFDIR, !window.contains(modified) else { return }
        unlinkRecoveryEntry(name, in: directory)
    }

    /// No flags: unlink a link itself, and refuse directories even if the
    /// entry changed after inspection.
    @discardableResult
    private func unlinkRecoveryEntry(_ name: String, in directory: Int32) -> Bool {
        if Darwin.unlinkat(directory, name, 0) == 0 {
            return true
        }
        let code = errno
        guard code != ENOENT else { return true }
        let detail = String(cString: strerror(code))
        Log.audio.error("Could not remove recovery file \(name, privacy: .public): \(detail, privacy: .public)")
        return false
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
        guard let name = claimedSpoolName(at: spoolURL) else { return }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            unlinkRecoveryEntry(name + Self.metadataSuffix, in: base)
        } catch {
            if !Self.isMissingFileError(error) {
                let detail = error.localizedDescription
                Log.audio.error(
                    "Could not open recovery directory to remove metadata \(name, privacy: .public): \(detail, privacy: .public)"
                )
            }
        }
    }

    private static let maxMetadataBytes = 65536

    private func readMetadata(for spoolURL: URL) -> ClaimedSpoolMetadata {
        guard let name = claimedSpoolName(at: spoolURL) else { return ClaimedSpoolMetadata() }
        do {
            let base = try openRecoveryDirectory()
            defer { Darwin.close(base) }
            return readMetadata(named: name + Self.metadataSuffix, in: base)
        } catch {
            if !Self.isMissingFileError(error) {
                Log.audio.warning("Could not open recovery directory to read metadata: \(error.localizedDescription, privacy: .public)")
            }
            return ClaimedSpoolMetadata()
        }
    }

    private func readMetadata(named name: String, in base: Int32) -> ClaimedSpoolMetadata {
        guard let data = readHardenedMetadataBytes(named: name, in: base) else {
            return ClaimedSpoolMetadata()
        }
        do {
            return try JSONDecoder().decode(ClaimedSpoolMetadata.self, from: data)
        } catch {
            let detail = error.localizedDescription
            Log.audio.warning(
                "Could not decode recovery metadata \(name, privacy: .public): \(detail, privacy: .public)"
            )
            return ClaimedSpoolMetadata()
        }
    }

    private func readHardenedMetadataBytes(named name: String, in base: Int32) -> Data? {
        let fd = Darwin.openat(base, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno != ENOENT {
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
            Log.audio.warning("Ignoring invalid recovery metadata file \(name, privacy: .public)")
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

    private func writeMetadata(_ metadata: ClaimedSpoolMetadata, named name: String, in base: Int32) {
        do {
            let data = try JSONEncoder().encode(metadata)
            // Write a sibling first, then replace the sidecar atomically.
            let temporary = ".recovery-metadata-\(UUID().uuidString)"
            let fd = Darwin.openat(base, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
            guard fd >= 0 else { throw Self.fileSystemError() }
            defer {
                Darwin.close(fd)
                unlinkRecoveryEntry(temporary, in: base)
            }
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
            guard Darwin.renameat(base, temporary, base, name) == 0 else { throw Self.fileSystemError() }
        } catch {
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
        purgeQuarantinedSpool(destination, in: quarantine, retaining: retentionWindow(now: .now))
    }

    private static func fileSystemError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}
