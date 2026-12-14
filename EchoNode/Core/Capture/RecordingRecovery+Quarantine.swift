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

        let fileManager = FileManager.default
        let name = target.lastPathComponent
        do {
            try fileManager.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
            let destination = uniqueQuarantineURL(forFileName: name)
            try fileManager.moveItem(at: target, to: destination)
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

    private func uniqueQuarantineURL(forFileName name: String) -> URL {
        let initial = quarantineDirectory.appending(path: name, directoryHint: .notDirectory)
        guard FileManager.default.fileExists(atPath: initial.path) else {
            return initial
        }
        return quarantineDirectory.appending(path: "\(UUID().uuidString)-\(name)", directoryHint: .notDirectory)
    }
}
