@testable import EchoNode
import Foundation
import Testing

struct RecordingRecoveryQuarantineTests {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func quarantineSweepExpiresOnlyItsOwnOldSpools() async throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let quarantine = recovery.quarantineDirectory
        try files.createDirectory(at: quarantine, withIntermediateDirectories: false)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        let expired = quarantine.appending(path: RecordingRecovery.legacyClaimedFileName)
        let collision = quarantine.appending(path: "\(UUID().uuidString)-\(expired.lastPathComponent)")
        let boundary = quarantine.appending(path: "recovery-claimed-boundary.raw")
        let pending = directory.appending(path: expired.lastPathComponent)
        let unrelated = quarantine.appending(path: "unrelated.raw")
        for file in [expired, collision, boundary, pending, unrelated] {
            try Data([0]).write(to: file)
            let modified = file == boundary ? cutoff : cutoff.addingTimeInterval(-1)
            try files.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }
        let nested = quarantine.appending(path: "recovery-claimed-directory.raw", directoryHint: .isDirectory)
        try files.createDirectory(at: nested, withIntermediateDirectories: false)
        try files.setAttributes([.modificationDate: cutoff.addingTimeInterval(-1)], ofItemAtPath: nested.path)

        await recovery.purgeExpiredQuarantinedRecordings(now: now)

        #expect(!files.fileExists(atPath: expired.path))
        #expect(!files.fileExists(atPath: collision.path))
        for file in [boundary, pending, unrelated, nested] {
            #expect(files.fileExists(atPath: file.path))
        }
    }

    @Test func quarantineSweepUsesTheLinksOwnTimestampAndNeverTouchesItsTarget() async throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let quarantine = recovery.quarantineDirectory
        try files.createDirectory(at: quarantine, withIntermediateDirectories: false)
        let target = directory.appending(path: "outside.raw")
        let link = quarantine.appending(path: RecordingRecovery.legacyClaimedFileName)
        let now = Date.now
        try Data([42]).write(to: target)
        try files.setAttributes([.modificationDate: now.addingTimeInterval(-8 * 24 * 60 * 60)], ofItemAtPath: target.path)
        try files.createSymbolicLink(at: link, withDestinationURL: target)

        await recovery.purgeExpiredQuarantinedRecordings(now: now)
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == target.path)

        await recovery.purgeExpiredQuarantinedRecordings(now: now.addingTimeInterval(8 * 24 * 60 * 60))
        #expect(!files.fileExists(atPath: link.path))
        #expect(try Data(contentsOf: target) == Data([42]))
    }

    @Test func quarantineDoesNotFollowASymlinkedDirectory() async throws {
        let directory = try makeTempDirectory()
        let outside = try makeTempDirectory()
        let files = FileManager.default
        defer {
            try? files.removeItem(at: directory)
            try? files.removeItem(at: outside)
        }
        let recovery = RecordingRecovery(baseDirectory: directory)
        try files.createSymbolicLink(at: recovery.quarantineDirectory, withDestinationURL: outside)
        let name = RecordingRecovery.legacyClaimedFileName
        let existing = outside.appending(path: name)
        let source = directory.appending(path: name)
        try Data([1]).write(to: existing)
        try Data([2]).write(to: source)

        await recovery.purgeExpiredQuarantinedRecordings(now: Date.now.addingTimeInterval(8 * 24 * 60 * 60))
        #expect(recovery.quarantineClaimedRecording(at: source, reason: "Test"))

        #expect(try files.contentsOfDirectory(atPath: outside.path) == [name])
        #expect(try Data(contentsOf: existing) == Data([1]))
        #expect(!files.fileExists(atPath: source.path))
    }

    @Test func quarantineAndRetryBookkeepingRefuseASymlinkedBase() async throws {
        let directory = try makeTempDirectory()
        let outside = try makeTempDirectory()
        let files = FileManager.default
        defer {
            try? files.removeItem(at: directory)
            try? files.removeItem(at: outside)
        }
        let base = directory.appending(path: "recovery", directoryHint: .isDirectory)
        try files.createSymbolicLink(at: base, withDestinationURL: outside)
        let recovery = RecordingRecovery(baseDirectory: base)
        let name = RecordingRecovery.legacyClaimedFileName
        let outsideSpool = outside.appending(path: name)
        let outsideSidecar = outside.appending(path: name + ".meta.json")
        try Data([1]).write(to: outsideSpool)
        let metadata = Data(#"{"failureCount":2,"volatileRecoveryAnnounced":false}"#.utf8)
        try metadata.write(to: outsideSidecar)
        let spool = base.appending(path: name)
        let reference = RecordingRecovery.ClaimedSpoolReference(id: name, url: spool)

        #expect(!recovery.quarantineClaimedRecording(at: spool, reason: "Test"))
        #expect(await recovery.recordFailedTranscription(for: reference, reason: "Test"))
        #expect(try Data(contentsOf: outsideSpool) == Data([1]))
        #expect(try Data(contentsOf: outsideSidecar) == metadata)
        #expect(try Set(files.contentsOfDirectory(atPath: outside.path)) == [name, outsideSidecar.lastPathComponent])
    }

    @Test func launchRecoveryLeavesInvalidSpoolsBehindASymlinkedBaseUntouched() throws {
        let directory = try makeTempDirectory()
        let outside = try makeTempDirectory()
        let files = FileManager.default
        defer {
            try? files.removeItem(at: directory)
            try? files.removeItem(at: outside)
        }
        let base = directory.appending(path: "recovery", directoryHint: .isDirectory)
        try files.createSymbolicLink(at: base, withDestinationURL: outside)
        let recovery = RecordingRecovery(baseDirectory: base)
        let active = RecordingRecovery.legacySpoolFileName
        let claimed = RecordingRecovery.legacyClaimedFileName
        let contents = [active: Data([1, 2, 3, 4]), claimed: Data([5]), claimed + ".meta.json": Data("{}".utf8)]
        for (name, data) in contents {
            try data.write(to: outside.appending(path: name))
        }

        let batch = recovery.claimPendingSpoolReferences()
        #expect(batch.references.isEmpty)
        #expect(!batch.promotionErrors.isEmpty)
        // A reference obtained before the base changed must also be refused.
        let url = base.appending(path: claimed)
        let reference = RecordingRecovery.ClaimedSpoolReference(id: claimed, url: url)
        guard case .unreadable = recovery.readClaimedSpool(reference) else {
            Issue.record("Expected read to fail before inspecting the truncated spool")
            return
        }
        #expect(!recovery.acknowledgeClaimedRecording(at: url))
        #expect(try Set(files.contentsOfDirectory(atPath: outside.path)) == Set(contents.keys))
        for (name, data) in contents {
            #expect(try Data(contentsOf: outside.appending(path: name)) == data)
        }
    }

    @Test func quarantineRefusesToMoveOrRemoveANonEmptySpoolDirectory() throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let spool = directory.appending(path: RecordingRecovery.legacyClaimedFileName, directoryHint: .isDirectory)
        try files.createDirectory(at: spool, withIntermediateDirectories: false)
        let contents = spool.appending(path: "contents")
        try Data([42]).write(to: contents)
        #expect(!recovery.acknowledgeClaimedRecording(at: spool))
        #expect(!recovery.quarantineClaimedRecording(at: spool, reason: "Test"))
        #expect(!files.fileExists(atPath: recovery.quarantineDirectory.path))

        // Quarantine must still leave the directory alone if the destination
        // cannot be opened and it would otherwise fall back to unlinking.
        try Data([1]).write(to: recovery.quarantineDirectory)

        #expect(!recovery.quarantineClaimedRecording(at: spool, reason: "Test"))
        #expect(try Data(contentsOf: contents) == Data([42]))
    }

    @Test func quarantineSweepRejectsTimestampsMoreThanAnHourAhead() async throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let quarantine = recovery.quarantineDirectory
        try files.createDirectory(at: quarantine, withIntermediateDirectories: false)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let withinTolerance = quarantine.appending(path: "recovery-claimed-within.raw")
        let tooFarAhead = quarantine.appending(path: "recovery-claimed-ahead.raw")
        try Data([1]).write(to: withinTolerance)
        try Data([2]).write(to: tooFarAhead)
        try files.setAttributes([.modificationDate: now.addingTimeInterval(3600)], ofItemAtPath: withinTolerance.path)
        try files.setAttributes([.modificationDate: now.addingTimeInterval(3601)], ofItemAtPath: tooFarAhead.path)

        await recovery.purgeExpiredQuarantinedRecordings(now: now)

        #expect(try Data(contentsOf: withinTolerance) == Data([1]))
        #expect(!files.fileExists(atPath: tooFarAhead.path))
    }

    @Test func anOldSpoolExpiresAsSoonAsItEntersQuarantine() throws {
        let directory = try makeTempDirectory()
        let files = FileManager.default
        defer { try? files.removeItem(at: directory) }
        let recovery = RecordingRecovery(baseDirectory: directory)
        let name = RecordingRecovery.legacyClaimedFileName
        let source = directory.appending(path: name)
        try Data([0]).write(to: source)
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-8 * 24 * 60 * 60)], ofItemAtPath: source.path)

        #expect(recovery.quarantineClaimedRecording(at: source, reason: "Test"))
        #expect(!files.fileExists(atPath: source.path))
        #expect(try files.contentsOfDirectory(atPath: recovery.quarantineDirectory.path).isEmpty)
    }
}
