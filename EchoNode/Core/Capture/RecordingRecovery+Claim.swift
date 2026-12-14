import Foundation

/// Durable two-phase claim and bounded validation for orphaned recovery spools.
nonisolated extension RecordingRecovery {
    /// An orphaned recording moved to the claimed path so it remains durable on
    /// disk until recovery explicitly finishes and calls `acknowledge()`.
    struct ClaimedRecording: Sendable {
        let samples: [Float]
        let url: URL
        private let onAcknowledge: @Sendable () -> Bool

        init(samples: [Float], url: URL, acknowledge: @escaping @Sendable () -> Bool) {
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

    /// Synchronous by design: atomically claims any orphaned spool into
    /// `claimedURL` before hotkey monitoring activates, so a new recording's
    /// `beginSpool()` can write to `spoolURL` while the claimed audio stays
    /// durable on disk until `ClaimedRecording.acknowledge()` removes it.
    ///
    /// If a previous launch claimed a recording and did not finish recovering
    /// it, that `claimedURL` is recovered first without losing it.
    func claimOrphanedRecording() -> ClaimedRecording? {
        claimOrphanedRecordingResult().recording
    }

    /// Same two-phase durable claim as `claimOrphanedRecording()`, returning a
    /// typed diagnostic for missing, short, truncated, oversized, or unreadable
    /// spool files.
    func claimOrphanedRecordingResult() -> ClaimResult {
        // Anything already queued must land before the file is moved or read.
        queue.sync {}
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: claimedURL.path) {
            let priorResult = readClaimedFile(at: claimedURL)
            switch priorResult {
            case .claimed, .unreadable:
                return priorResult
            case .tooShort, .truncated, .oversized:
                _ = removeFile(at: claimedURL)
                if !fileManager.fileExists(atPath: spoolURL.path) {
                    return priorResult
                }
            case .none:
                break
            }
        }
        guard fileManager.fileExists(atPath: spoolURL.path) else { return .none }
        do {
            try fileManager.moveItem(at: spoolURL, to: claimedURL)
        } catch {
            Log.audio.error("Could not claim orphaned recording spool: \(error.localizedDescription, privacy: .public)")
            return .unreadable(error.localizedDescription)
        }
        let result = readClaimedFile(at: claimedURL)
        switch result {
        case .tooShort, .truncated, .oversized:
            _ = removeFile(at: claimedURL)
        case .claimed, .none, .unreadable:
            break
        }
        return result
    }

    /// Unlinks the claimed recovery file once recovery completes durably.
    @discardableResult
    func acknowledgeClaimedRecording(at url: URL? = nil) -> Bool {
        let target = (url ?? claimedURL).standardizedFileURL
        guard target == claimedURL.standardizedFileURL else { return false }
        return removeFile(at: target)
    }

    private func readClaimedFile(at url: URL) -> ClaimResult {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            if Self.isMissingFileError(error) {
                return .none
            }
            Log.audio.error("Could not inspect claimed recording spool: \(error.localizedDescription, privacy: .public)")
            return .unreadable(error.localizedDescription)
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            Log.audio.error("Claimed recording spool is not a regular file; skipping recovery")
            return .unreadable("Not a regular file")
        }
        guard let byteCount = (attributes[.size] as? NSNumber)?.intValue, byteCount >= 0 else {
            Log.audio.error("Could not determine claimed recording spool size")
            return .unreadable("Missing file size")
        }
        if let invalid = validateByteCount(byteCount) {
            return invalid
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if Self.isMissingFileError(error) {
                return .none
            }
            Log.audio.error("Could not read claimed recording spool: \(error.localizedDescription, privacy: .public)")
            return .unreadable(error.localizedDescription)
        }
        if let invalid = validateByteCount(data.count) {
            return invalid
        }
        var samples = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = samples.withUnsafeMutableBytes { destination in
            data.copyBytes(to: destination)
        }
        Log.audio.info("Claimed an orphaned recording from a previous session: \(samples.count, privacy: .public) samples")
        return .claimed(
            ClaimedRecording(samples: samples, url: url) { [self] in
                acknowledgeClaimedRecording(at: url)
            }
        )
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
            try FileManager.default.removeItem(at: url)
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
