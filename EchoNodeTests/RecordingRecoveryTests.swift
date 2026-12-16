import Darwin
@testable import EchoNode
import Foundation
import Testing

/// `RecordingRecovery`'s spool → durable claim → acknowledge contract, exercised
/// against a temporary directory and using the production `SpoolHandle` path.
struct RecordingRecoveryTests {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Long enough to clear `SpeechTrimming.minimumTranscribableSamples`
    /// (0.3s at the app's target sample rate).
    private func transcribableSamples(value: Float = 0.5) -> [Float] {
        Array(repeating: value, count: SpeechTrimming.minimumTranscribableSamples + 100)
    }

    private func claimedFileNames(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter(RecordingRecovery.isClaimedFileName)
            .sorted()
    }

    @Test func claimAtomicallyMovesSpoolToUniqueClaimedFileAndReadsBackTheSameSamples() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let samples = transcribableSamples()

        let spool = recovery.beginSpool()
        recovery.append(samples, to: spool)

        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == samples)
        #expect(!FileManager.default.fileExists(atPath: spool.url.path))
        #expect(recovery.activeSpoolURLs.isEmpty)
        #expect(FileManager.default.fileExists(atPath: claimed.url.path))
        #expect(RecordingRecovery.isClaimedFileName(claimed.url.lastPathComponent))
        #expect(claimed.id == claimed.url.lastPathComponent)
    }

    @Test func unacknowledgedClaimSurvivesNextLaunchUntilAcknowledged() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let samples = transcribableSamples()

        let spool = recovery.beginSpool()
        recovery.append(samples, to: spool)

        let firstClaim = try #require(recovery.claimOrphanedRecording())
        #expect(firstClaim.samples == samples)

        // Simulating a second launch after an interrupted recovery: the claimed
        // file is still on disk with the exact same stable ID.
        let relaunched = RecordingRecovery(baseDirectory: directory)
        let secondClaim = try #require(relaunched.claimOrphanedRecording())
        #expect(secondClaim.samples == samples)
        #expect(secondClaim.id == firstClaim.id)

        #expect(secondClaim.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: secondClaim.url.path))
        #expect(relaunched.claimOrphanedRecordings().isEmpty)
    }

    @Test func bothPriorClaimedSpoolAndNewerActiveSpoolArePreservedInOrder() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let older = transcribableSamples(value: 0.25)
        let newer = transcribableSamples(value: 0.75)

        let firstSpool = recovery.beginSpool()
        recovery.append(older, to: firstSpool)
        let priorClaim = try #require(recovery.claimOrphanedRecording())
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: priorClaim.url.path
        )

        // A second recording crashes before the prior claimed recording was acknowledged.
        let secondSpool = recovery.beginSpool()
        recovery.append(newer, to: secondSpool)
        #expect(recovery.waitUntilIdle(timeout: 2))

        let relaunched = RecordingRecovery(baseDirectory: directory)
        let claimed = relaunched.claimOrphanedRecordings()

        #expect(claimed.count == 2)
        #expect(claimed[0].id == priorClaim.id)
        #expect(claimed[0].samples == older)
        #expect(claimed[1].samples == newer)
        #expect(claimed[0].id != claimed[1].id)
        #expect(!FileManager.default.fileExists(atPath: relaunched.spoolURL.path))

        #expect(claimed[0].acknowledge())
        #expect(claimed[1].acknowledge())
        #expect(try claimedFileNames(in: directory).isEmpty)
    }

    @Test func legacyClaimedSpoolFileIsStillRecovered() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let samples = transcribableSamples(value: 0.4)
        try samples.withUnsafeBytes { raw in
            try Data(raw).write(to: recovery.legacyClaimedURL)
        }

        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == samples)
        #expect(claimed.id == RecordingRecovery.legacyClaimedFileName)
        #expect(claimed.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: recovery.legacyClaimedURL.path))
    }

    @Test func aNewRecordingCanUseTheActiveSpoolWhileAClaimedRecoveryIsStillPending() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let orphaned = transcribableSamples()
        let fresh = Array(repeating: Float(0.2), count: SpeechTrimming.minimumTranscribableSamples + 50)

        let firstSpool = recovery.beginSpool()
        recovery.append(orphaned, to: firstSpool)

        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == orphaned)

        // A new recording starts while the claimed recording is still being transcribed.
        let secondSpool = recovery.beginSpool()
        recovery.append(fresh, to: secondSpool)
        recovery.endSpool()
        #expect(recovery.waitUntilIdle(timeout: 2))

        #expect(FileManager.default.fileExists(atPath: claimed.url.path))
        #expect(claimed.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: claimed.url.path))
    }

    @Test func endSpoolDeletesTheFileSoNothingIsClaimedAfterANormalEnd() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        let spool = recovery.beginSpool()
        recovery.append(transcribableSamples(), to: spool)

        recovery.endSpool()

        #expect(recovery.claimOrphanedRecordings().isEmpty)
    }

    @Test func stoppingLeavesADirectoryThatReplacedTheActiveSpoolUntouched() throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let spool = recovery.beginSpool()
        try #require(recovery.waitUntilIdle(timeout: 5))

        try files.removeItem(at: spool.url)
        try files.createDirectory(at: spool.url, withIntermediateDirectories: false)
        let contents = spool.url.appending(path: "contents")
        try Data([42]).write(to: contents)

        recovery.endSpool()
        #expect(recovery.waitUntilIdle(timeout: 5))

        #expect(try Data(contentsOf: contents) == Data([42]))
    }

    @Test func recordingsShorterThanTheTranscribableFloorAreDiscarded() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let tooShort = Array(repeating: Float(0.5), count: SpeechTrimming.minimumTranscribableSamples - 1)

        let spool = recovery.beginSpool()
        recovery.append(tooShort, to: spool)

        let result = recovery.claimOrphanedRecordingResult()
        if case let .tooShort(count) = result {
            #expect(count == tooShort.count)
        } else {
            Issue.record("Expected .tooShort, got \(result)")
        }
        #expect(try claimedFileNames(in: directory).isEmpty)
    }

    @Test func truncatedMisalignedSpoolIsRejectedCleanlyWithoutCrashing() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let validBytes = SpeechTrimming.minimumTranscribableSamples * MemoryLayout<Float>.size
        let misaligned = Data(repeating: 0x1A, count: validBytes + 3)
        try misaligned.write(to: recovery.spoolURL)

        let result = recovery.claimOrphanedRecordingResult()
        if case let .truncated(byteCount) = result {
            #expect(byteCount == misaligned.count)
        } else {
            Issue.record("Expected .truncated, got \(result)")
        }
        #expect(try claimedFileNames(in: directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: recovery.spoolURL.path))
    }

    @Test func oversizedSpoolIsRejectedBeforeReadingIntoMemory() throws {
        let directory = try makeTempDirectory()
        let limit = SpeechTrimming.minimumTranscribableSamples * MemoryLayout<Float>.size
        let recovery = RecordingRecovery(baseDirectory: directory, maxRecoveryBytes: limit)
        let oversized = Data(repeating: 0, count: limit + 16)
        try oversized.write(to: recovery.spoolURL)

        let result = recovery.claimOrphanedRecordingResult()
        if case let .oversized(byteCount, maxBytes) = result {
            #expect(byteCount == oversized.count)
            #expect(maxBytes == limit)
        } else {
            Issue.record("Expected .oversized, got \(result)")
        }
        #expect(try claimedFileNames(in: directory).isEmpty)
    }

    @Test func symbolicLinkSpoolIsRefusedWithoutFollowingTarget() throws {
        let directory = try makeTempDirectory()
        let outside = try makeTempDirectory().appending(path: "outside.raw")
        try transcribableSamples().withUnsafeBytes { raw in
            try Data(raw).write(to: outside)
        }
        let recovery = RecordingRecovery(baseDirectory: directory)
        try FileManager.default.createSymbolicLink(at: recovery.spoolURL, withDestinationURL: outside)

        let result = recovery.claimOrphanedRecordingResult()
        if case .unreadable = result {
            // Expected: O_NOFOLLOW rejects the symlink cleanly.
        } else {
            Issue.record("Expected .unreadable for symbolic link, got \(result)")
        }
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func anUnpromotedOrphanSurvivesSubsequentBeginSpoolAndEndSpool() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let orphaned = transcribableSamples(value: 0.3)
        try orphaned.withUnsafeBytes { raw in
            try Data(raw).write(to: recovery.spoolURL)
        }

        // Start and cleanly finish a new recording without claiming first:
        // because each session writes to a unique `recovery-<UUID>.raw`,
        // `beginSpool()` and `endSpool()` never overwrite or unlink the orphan.
        let freshSpool = recovery.beginSpool()
        #expect(freshSpool.url != recovery.spoolURL)
        recovery.append(transcribableSamples(value: 0.8), to: freshSpool)
        recovery.endSpool()
        #expect(recovery.waitUntilIdle(timeout: 2))

        #expect(FileManager.default.fileExists(atPath: recovery.spoolURL.path))
        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == orphaned)
        #expect(claimed.acknowledge())
    }

    @Test func fifoAtSpoolPathIsRefusedWithoutBlocking() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        #expect(Darwin.mkfifo(recovery.spoolURL.path, 0o600) == 0)

        let result = recovery.claimOrphanedRecordingResult()
        if case .unreadable = result {
            // Expected: `O_NONBLOCK` prevents blocking and `fstat` rejects the FIFO.
        } else {
            Issue.record("Expected .unreadable for FIFO, got \(result)")
        }
    }

    @Test func claimingWithNoSpoolFileReturnsNone() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())

        if case .none = recovery.claimOrphanedRecordingResult() {
            // Expected
        } else {
            Issue.record("Expected .none for empty directory")
        }
    }

    @Test func aChunkBoundToAnEndedRecordingIsDroppedNotWrittenIntoTheNextOne() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let first = recovery.beginSpool()
        recovery.append([0.1, 0.1], to: first)
        recovery.endSpool()
        let second = recovery.beginSpool()

        recovery.append([0.9, 0.9, 0.9], to: first)
        recovery.append([0.4, 0.4], to: second)

        #expect(recovery.waitUntilIdle(timeout: 2))
        let data = try Data(contentsOf: second.url)
        let spooled = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(spooled == [0.4, 0.4])
    }

    @Test func phaseOneClaimsReferencesWithoutReadingAndQuarantinesUnreadableSymlinkOnce() throws {
        let directory = try makeTempDirectory()
        let outside = try makeTempDirectory().appending(path: "outside.raw")
        try transcribableSamples().withUnsafeBytes { raw in
            try Data(raw).write(to: outside)
        }
        let recovery = RecordingRecovery(baseDirectory: directory)
        try FileManager.default.createSymbolicLink(at: recovery.spoolURL, withDestinationURL: outside)

        let firstBatch = recovery.claimPendingSpoolReferences()
        #expect(firstBatch.promotionErrors.isEmpty)
        let reference = try #require(firstBatch.references.first)

        let result = recovery.readClaimedSpool(reference)
        if case .unreadable = result {
            // Expected: symlink rejected and quarantined without touching target.
        } else {
            Issue.record("Expected .unreadable for symlink, got \(result)")
        }
        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(try claimedFileNames(in: directory).isEmpty)
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: recovery.quarantineDirectory.path)
        #expect(quarantined == [reference.id])
        #expect(recovery.claimPendingSpoolReferences().references.isEmpty)
    }

    @Test func retryMetadataTracksFailuresAndIsRemovedOnAcknowledge() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let spool = recovery.beginSpool()
        recovery.append(transcribableSamples(), to: spool)

        let reference = try #require(recovery.claimPendingSpoolReferences().references.first)
        #expect(recovery.failureCount(for: reference) == 0)
        #expect(recovery.recordFailure(for: reference, reason: "Test") == 1)
        #expect(recovery.recordFailure(for: reference, reason: "Test") == 2)
        #expect(recovery.failureCount(for: reference) == 2)
        #expect(FileManager.default.fileExists(atPath: recovery.metadataURL(for: reference.url).path))

        #expect(recovery.acknowledgeClaimedRecording(at: reference.url))
        #expect(!FileManager.default.fileExists(atPath: reference.url.path))
        #expect(!FileManager.default.fileExists(atPath: recovery.metadataURL(for: reference.url).path))
    }
}
