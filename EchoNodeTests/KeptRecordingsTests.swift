@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
struct KeptRecordingsTests {
    @Test func aDictationIsLinkedToItsRecordingWhileKeepingIsOn() async throws {
        let rig = try KeptRecordingsRig()

        let entry = rig.record()
        await rig.store.settleRecordingWrites()

        let name = try #require(entry.audioFileName)
        #expect(rig.files.contains(name))
        #expect(try rig.recordingNames() == [name])
    }

    @Test func nothingIsKeptWhileTheSettingIsOff() async throws {
        let rig = try KeptRecordingsRig(keeping: false)

        let entry = rig.record()
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(FileManager.default.fileExists(atPath: rig.files.directory.path) == false)
    }

    @Test func aDictationRecordedWithoutAudioKeepsNothing() async throws {
        let rig = try KeptRecordingsRig()

        let entry = rig.store.record(text: "typed", rawText: "typed", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
    }

    @Test func deletingAnEntryDeletesItsAudioAndOnlyItsAudio() async throws {
        let rig = try KeptRecordingsRig()
        let removed = rig.record("remove")
        let kept = rig.record("keep")
        await rig.store.settleRecordingWrites()
        let keptName = try #require(kept.audioFileName)

        rig.store.delete(removed)

        #expect(try rig.recordingNames() == [keptName])
        #expect(try rig.entries().map(\.text) == ["keep"])
    }

    @Test func anEntryDeletedWhileItsAudioIsBeingEncodedLeavesNoFileBehind() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record()

        rig.store.delete(entry)
        await rig.store.settleRecordingWrites()

        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func turningKeepingOffWhileAnEncodeIsPendingLeavesNoFileBehind() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record()

        rig.keeps.isOn = false
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func deletingAllRecordingsKeepsTheTextAndClearsTheLinks() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record("stays")
        await rig.store.settleRecordingWrites()
        #expect(entry.audioFileName != nil)

        rig.keeps.isOn = false
        await rig.store.deleteAllRecordings()

        #expect(entry.audioFileName == nil)
        #expect(entry.text == "stays")
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func purgeDeletesRecordingsPastSevenDaysAndForgetsTheirLinks() async throws {
        let rig = try KeptRecordingsRig()
        let old = rig.record("old")
        await rig.store.settleRecordingWrites()
        rig.clock.date.addTimeInterval(5 * 24 * 60 * 60)
        let recent = rig.record("recent")
        await rig.store.settleRecordingWrites()
        rig.clock.date.addTimeInterval(3 * 24 * 60 * 60)

        await rig.store.reconcileRecordings()

        #expect(old.audioFileName == nil)
        let recentName = try #require(recent.audioFileName)
        #expect(try rig.recordingNames() == [recentName])
        #expect(try rig.entries().count == 2)
    }

    @Test func turningKeepingOffAndBackOnDoesNotResurrectAPendingEncode() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record()

        rig.keeps.isOn = false
        await rig.store.deleteAllRecordings()
        rig.keeps.isOn = true
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func deletingAllRecordingsWorksEvenWhenNothingHasBeenMeasuredYet() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record()
        await rig.store.settleRecordingWrites()
        #expect(entry.audioFileName != nil)

        // The Library's "space used" figure can still read 0 here; the cleanup
        // must not depend on it.
        await rig.store.deleteAllRecordings()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func reconcilingWithKeepingOffDeletesEverythingAndClearsTheLinks() async throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record("recent")
        await rig.store.settleRecordingWrites()
        #expect(entry.audioFileName != nil)

        // The setting went off, but the app quit before the cleanup finished.
        rig.keeps.isOn = false
        await rig.store.reconcileRecordings()

        #expect(entry.audioFileName == nil)
        #expect(entry.text == "recent")
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func reconcilingDeletesRecordingsNoEntryLinksToAndKeepsTheLinkedOnes() async throws {
        let rig = try KeptRecordingsRig()
        let linked = rig.record()
        await rig.store.settleRecordingWrites()
        let linkedName = try #require(linked.audioFileName)
        // An encode that finished just before a crash, before its link was saved.
        let orphan = try rig.files.write(KeptRecordingsRig.audio)

        await rig.store.reconcileRecordings()

        #expect(!rig.files.contains(orphan))
        #expect(try rig.recordingNames() == [linkedName])
        #expect(linked.audioFileName == linkedName)
    }

    @Test func theOrphanSweepLeavesFilesAloneWhileAnEncodeIsInFlight() async throws {
        let rig = try KeptRecordingsRig()
        let pending = rig.record()
        // Stands for a finished-but-not-yet-attached file of the in-flight write.
        let inFlight = try rig.files.write(KeptRecordingsRig.audio)

        await rig.store.deleteUnlinkedRecordings()
        #expect(rig.files.contains(inFlight))

        await rig.store.settleRecordingWrites()
        await rig.store.deleteUnlinkedRecordings()
        #expect(!rig.files.contains(inFlight))
        #expect(pending.audioFileName != nil)
    }

    @Test func aSweepThatStartsBeforeAWriteDoesNotDeleteAnythingOfIt() async throws {
        let rig = try KeptRecordingsRig()
        let orphan = try rig.files.write(KeptRecordingsRig.audio)

        let sweep = Task { await rig.store.deleteUnlinkedRecordings() }
        let entry = rig.record()
        _ = await sweep.value
        await rig.store.settleRecordingWrites()

        #expect(rig.files.contains(orphan))
        let name = try #require(entry.audioFileName)
        #expect(rig.files.contains(name))
    }

    @Test func sweepingAFolderWithManyLinkedRecordingsKeepsThemAllAndRemovesTheOrphan() async throws {
        let rig = try KeptRecordingsRig()
        try rig.addFiles(count: 1500)
        let context = rig.container.mainContext
        for name in try rig.recordingNames() {
            let entry = DictationHistoryEntry(
                text: "t", rawText: "t", timestamp: Date(), targetAppBundleID: nil, duration: 1, engine: "parakeet"
            )
            entry.audioFileName = name
            context.insert(entry)
        }
        try context.save()
        let orphan = "1800000000-FFFFFFFF-0000-0000-0000-000000000000.m4a"
        try Data([1]).write(to: rig.files.directory.appending(path: orphan))

        await rig.store.deleteUnlinkedRecordings()

        #expect(!rig.files.contains(orphan))
        #expect(try rig.recordingNames().count == 1500)
    }

    @Test func replacingTheTextUpdatesTheEntryAndBumpsTheEditCount() throws {
        let rig = try KeptRecordingsRig()
        let entry = rig.record("old text")
        entry.confidenceData = Data([1])

        rig.store.replaceText(of: entry, text: "new text", rawText: "new raw", engine: "whisper")

        #expect(entry.text == "new text")
        #expect(entry.rawText == "new raw")
        #expect(entry.engine == "whisper")
        #expect(entry.confidenceData == nil)
        #expect(rig.store.textEdits == 1)
    }

    @Test func aStoreWithoutRecordingsFilesIgnoresAudio() async throws {
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = HistoryStore(context: container.mainContext)

        let entry = store.record(
            text: "a", rawText: "a", targetAppBundleID: nil, duration: 1, engine: "parakeet", audio: KeptRecordingsRig.audio
        )
        await store.settleRecordingWrites()
        await store.reconcileRecordings()

        #expect(entry.audioFileName == nil)
        #expect(await store.recordingsByteCount() == 0)
    }
}
