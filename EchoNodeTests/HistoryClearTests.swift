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
}
