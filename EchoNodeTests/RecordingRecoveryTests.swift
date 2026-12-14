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
    private func transcribableSamples() -> [Float] {
        Array(repeating: Float(0.5), count: SpeechTrimming.minimumTranscribableSamples + 100)
    }

    @Test func claimAtomicallyMovesSpoolToClaimedFileAndReadsBackTheSameSamples() throws {
        let directory = try makeTempDirectory()
        let recovery = RecordingRecovery(baseDirectory: directory)
        let samples = transcribableSamples()

        let spool = recovery.beginSpool()
        recovery.append(samples, to: spool)

        let claimed = try #require(recovery.claimOrphanedRecording())
        #expect(claimed.samples == samples)
        #expect(!FileManager.default.fileExists(atPath: recovery.spoolURL.path))
        #expect(FileManager.default.fileExists(atPath: recovery.claimedURL.path))
        #expect(claimed.url == recovery.claimedURL)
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
        // file is still on disk and is recovered again without losing audio.
        let relaunched = RecordingRecovery(baseDirectory: directory)
        let secondClaim = try #require(relaunched.claimOrphanedRecording())
        #expect(secondClaim.samples == samples)

        #expect(secondClaim.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: relaunched.claimedURL.path))
        #expect(relaunched.claimOrphanedRecording() == nil)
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

        #expect(FileManager.default.fileExists(atPath: recovery.claimedURL.path))
        #expect(claimed.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: recovery.claimedURL.path))
    }

    @Test func endSpoolDeletesTheFileSoNothingIsClaimedAfterANormalEnd() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        let spool = recovery.beginSpool()
        recovery.append(transcribableSamples(), to: spool)

        recovery.endSpool()

        #expect(recovery.claimOrphanedRecording() == nil)
    }

    @Test func recordingsShorterThanTheTranscribableFloorAreDiscarded() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        let tooShort = Array(repeating: Float(0.5), count: SpeechTrimming.minimumTranscribableSamples - 1)

        let spool = recovery.beginSpool()
        recovery.append(tooShort, to: spool)

        let result = recovery.claimOrphanedRecordingResult()
        if case let .tooShort(count) = result {
            #expect(count == tooShort.count)
        } else {
            Issue.record("Expected .tooShort, got \(result)")
        }
        #expect(!FileManager.default.fileExists(atPath: recovery.claimedURL.path))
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
        #expect(!FileManager.default.fileExists(atPath: recovery.claimedURL.path))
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
        #expect(!FileManager.default.fileExists(atPath: recovery.claimedURL.path))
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
        let data = try Data(contentsOf: directory.appending(path: "recovery.raw"))
        let spooled = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(spooled == [0.4, 0.4])
    }
}
