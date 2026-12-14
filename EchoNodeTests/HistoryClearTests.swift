@testable import EchoNode
import Foundation
import Testing

/// Clearing History: what happens to the kept recordings, when the Library is
/// told to re-measure, and what a dictation recorded mid-clear keeps.
@MainActor
struct HistoryClearTests {
    @Test func clearingTheHistoryDeletesEveryRecording() async throws {
        let rig = try KeptRecordingsRig()
        rig.record("one")
        rig.record("two")
        await rig.store.settleRecordingWrites()
        #expect(try rig.recordingNames().count == 2)

        await rig.store.deleteAll()

        #expect(try rig.recordingNames().isEmpty)
        #expect(try rig.entries().isEmpty)
    }

    @Test func clearingTheHistoryReportsTheFreedSpaceOnlyOnceTheFilesAreGone() async throws {
        let rig = try KeptRecordingsRig()
        rig.record("one")
        await rig.store.settleRecordingWrites()
        let before = rig.store.recordingsRevision

        await rig.store.deleteAll()

        // The Library re-measures when this moves, so it must move after the
        // deletion, not before it.
        #expect(rig.store.recordingsRevision == before + 1)
        #expect(try rig.recordingNames().isEmpty)
    }

    /// The folder sweep used to run on the main actor, which froze the UI for
    /// as long as enumerating, resolving and unlinking every recording took.
    @Test func clearingTheHistoryDeletesTheFilesOffTheMainActor() async throws {
        let rig = try KeptRecordingsRig()
        try rig.addFiles(count: 2000)

        // A main-actor heartbeat. A sweep on the main actor would hold the
        // actor for its whole duration and get no ticks in.
        let ticks = Ticks()
        let heartbeat = Task {
            while !Task.isCancelled {
                ticks.bump()
                await Task.yield()
            }
        }
        for _ in 0 ..< 1000 where ticks.value == 0 {
            await Task.yield()
        }
        let before = ticks.value

        await rig.store.deleteAll()
        heartbeat.cancel()

        #expect(before > 0)
        #expect(ticks.value > before)
        #expect(try rig.recordingNames().isEmpty)
    }

    /// A dictation recorded while History is being cleared belongs to the
    /// history that comes after the clear: its row survives, so its file must
    /// too, even when the sweep is already looking at that folder.
    @Test func aDictationRecordedWhileTheHistoryIsClearedKeepsItsAudio() async throws {
        let gate = SweepGate()
        let rig = try KeptRecordingsRig(beforeSweep: { await gate.hold() })
        let old = rig.record("old")
        await rig.store.settleRecordingWrites()
        let oldName = try #require(old.audioFileName)
        let revisionAfterOld = rig.store.recordingsRevision

        let clear = Task { await rig.store.deleteAll() }
        await gate.waitUntilHeld()

        // The rows are gone and the sweep is open, so this is a dictation made
        // "during" the clear.
        let fresh = rig.record("fresh")
        await rig.store.settleRecordingWrites()
        let freshName = try #require(fresh.audioFileName)
        #expect(rig.files.contains(freshName))
        // Only the attach has bumped it: the sweep has not finished.
        #expect(rig.store.recordingsRevision == revisionAfterOld + 1)

        await gate.release()
        await clear.value

        #expect(rig.store.recordingsRevision == revisionAfterOld + 2)
        #expect(!rig.files.contains(oldName))
        #expect(rig.files.contains(freshName))
        #expect(try rig.recordingNames() == [freshName])
        #expect(try rig.entries().map(\.text) == ["fresh"])
    }

    @Test func clearingHistoryWhileAnEncodeIsPendingLeavesNoAudioBehind() async throws {
        let rig = try KeptRecordingsRig()
        rig.record()

        await rig.store.deleteAll()
        await rig.store.settleRecordingWrites()

        #expect(try rig.entries().isEmpty)
        #expect(try rig.recordingNames().isEmpty)
    }

    /// The encoder builds a recording under `<name>.m4a.part` and moves it into
    /// place afterwards; a sweep that unlinked that file would fail the write
    /// it was trying to protect.
    @Test func aSweepLeavesAReservedRecordingsPartFileAloneUntilItIsFinished() async throws {
        let gate = SweepGate()
        let rig = try KeptRecordingsRig(beforeSweep: { await gate.hold() })
        let seeded = rig.record("seeded")
        await rig.store.settleRecordingWrites()
        let seededName = try #require(seeded.audioFileName)
        let seededURL = try #require(rig.files.url(for: seededName))

        let clear = Task { await rig.store.deleteAll() }
        await gate.waitUntilHeld()

        // A recording the store has reserved but not yet moved into place: a
        // valid encoding sitting under the `.part` name.
        let name = RecordingFiles.fileName(date: rig.clock.date, id: UUID())
        let partName = RecordingFiles.partialFileName(for: name)
        rig.store.purgeExclusions.protect(name, partName)
        let partURL = rig.files.directory.appending(path: partName)
        try FileManager.default.copyItem(at: seededURL, to: partURL)

        await gate.release()
        await clear.value

        #expect(rig.files.contains(partName))
        #expect(!rig.files.contains(seededName))

        // Once the write finishes its move, the file is a playable recording.
        let finishedURL = rig.files.directory.appending(path: name)
        try FileManager.default.moveItem(at: partURL, to: finishedURL)
        let decoded = try await AudioFileDecoder.decode(fileURL: #require(rig.files.url(for: name)))
        #expect(decoded.duration > 0)
    }

    /// A recording reserves both names it will use: the finished `.m4a` and the
    /// `.part` file it is written under.
    @Test func recordingAudioReservesTheM4AAndThePartFileItIsBuiltUnder() async throws {
        let rig = try KeptRecordingsRig()
        let purge = rig.store.purgeExclusions.register()
        defer { rig.store.purgeExclusions.unregister(purge) }

        let entry = rig.record()
        await rig.store.settleRecordingWrites()
        let name = try #require(entry.audioFileName)

        #expect(rig.store.purgeExclusions.protects(name, for: purge))
        #expect(rig.store.purgeExclusions.protects(RecordingFiles.partialFileName(for: name), for: purge))
    }

    /// A sweep protects only the recordings that started after *it* began. One
    /// that began before this dictation existed must not shield it from a later
    /// sweep, or the file would be stranded on disk for good.
    @Test func aSweepOnlyProtectsTheRecordingsThatStartedAfterItDid() async throws {
        let gate = SweepGate()
        let rig = try KeptRecordingsRig(beforeSweep: { await gate.hold() })
        let before = rig.record("before")
        await rig.store.settleRecordingWrites()
        let beforeName = try #require(before.audioFileName)

        let firstClear = Task { await rig.store.deleteAll() }
        await gate.waitUntilHeld()

        let during = rig.record("during")
        await rig.store.settleRecordingWrites()
        let duringName = try #require(during.audioFileName)

        // A second sweep starts now, after that recording existed: its file is
        // this sweep's to delete.
        await rig.store.deleteAllRecordings()

        await gate.release()
        await firstClear.value

        #expect(!rig.files.contains(beforeName))
        #expect(!rig.files.contains(duringName))
        #expect(try rig.recordingNames().isEmpty)
        #expect(during.audioFileName == nil)
    }
}
