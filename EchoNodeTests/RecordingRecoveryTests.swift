@testable import EchoNode
import Foundation
import Testing

/// `RecordingRecovery`'s spool → claim → delete contract, made testable by
/// injecting a temporary base directory (audit finding, `docs/AUDIT-2026-07
/// -30.md` §4) instead of the real app-support directory.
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

    @Test func claimReadsBackTheSameSamplesTheSpoolWasAppended() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        let samples = transcribableSamples()

        recovery.beginSpool()
        recovery.append(samples)

        #expect(recovery.claimOrphanedRecording() == samples)
    }

    @Test func claimDeletesTheSpoolFileSoItCannotBeClaimedTwice() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        recovery.beginSpool()
        recovery.append(transcribableSamples())

        _ = recovery.claimOrphanedRecording()

        #expect(recovery.claimOrphanedRecording() == nil)
    }

    @Test func endSpoolDeletesTheFileSoNothingIsClaimedAfterANormalEnd() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        recovery.beginSpool()
        recovery.append(transcribableSamples())

        recovery.endSpool()

        #expect(recovery.claimOrphanedRecording() == nil)
    }

    @Test func recordingsShorterThanTheTranscribableFloorAreDiscarded() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())
        let tooShort = Array(repeating: Float(0.5), count: SpeechTrimming.minimumTranscribableSamples - 1)

        recovery.beginSpool()
        recovery.append(tooShort)

        #expect(recovery.claimOrphanedRecording() == nil)
    }

    @Test func claimingWithNoSpoolFileReturnsNil() throws {
        let recovery = try RecordingRecovery(baseDirectory: makeTempDirectory())

        #expect(recovery.claimOrphanedRecording() == nil)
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
