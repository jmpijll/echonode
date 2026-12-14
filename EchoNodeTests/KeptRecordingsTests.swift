@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
struct KeptRecordingsTests {
    private final nonisolated class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    /// Counts main-actor turns; see `clearingTheHistoryDeletesTheFilesOffTheMainActor`.
    private final nonisolated class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int {
            lock.withLock { count }
        }

        func bump() {
            lock.withLock { count += 1 }
        }
    }

    private struct Rig {
        let store: HistoryStore
        let container: ModelContainer
        let files: RecordingFiles
        let clock: Clock
        let keeps: Keeps

        func entries() throws -> [DictationHistoryEntry] {
            try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        }

        func recordingNames() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: files.directory.path).sorted()
        }
    }

    private final class Keeps {
        var isOn = true
    }

    private func makeRig(keeping: Bool = true) throws -> Rig {
        let container = try ModelContainer(for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let clock = Clock()
        let keeps = Keeps()
        keeps.isOn = keeping
        let directory = try GeneratedAudioFile.makeDirectory().appending(path: "Recordings", directoryHint: .isDirectory)
        let files = RecordingFiles(directory: directory) { clock.date }
        let store = HistoryStore(context: container.mainContext, recordings: files, keepsRecordings: { keeps.isOn })
        return Rig(store: store, container: container, files: files, clock: clock, keeps: keeps)
    }

    private let audio = (0 ..< 8000).map { 0.3 * Float(sin(Double($0) / 20)) }

    private func record(_ rig: Rig, _ text: String = "hello", audio: [Float]? = nil) -> DictationHistoryEntry {
        rig.store.record(
            text: text, rawText: text, targetAppBundleID: nil, duration: 1, engine: "parakeet", audio: audio ?? self.audio
        )
    }

    @Test func aDictationIsLinkedToItsRecordingWhileKeepingIsOn() async throws {
        let rig = try makeRig()

        let entry = record(rig)
        await rig.store.settleRecordingWrites()

        let name = try #require(entry.audioFileName)
        #expect(rig.files.contains(name))
        #expect(try rig.recordingNames() == [name])
    }

    @Test func nothingIsKeptWhileTheSettingIsOff() async throws {
        let rig = try makeRig(keeping: false)

        let entry = record(rig)
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(FileManager.default.fileExists(atPath: rig.files.directory.path) == false)
    }

    @Test func aDictationRecordedWithoutAudioKeepsNothing() async throws {
        let rig = try makeRig()

        let entry = rig.store.record(text: "typed", rawText: "typed", targetAppBundleID: nil, duration: 1, engine: "parakeet")
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
    }

    @Test func deletingAnEntryDeletesItsAudioAndOnlyItsAudio() async throws {
        let rig = try makeRig()
        let removed = record(rig, "remove")
        let kept = record(rig, "keep")
        await rig.store.settleRecordingWrites()
        let keptName = try #require(kept.audioFileName)

        rig.store.delete(removed)

        #expect(try rig.recordingNames() == [keptName])
        #expect(try rig.entries().map(\.text) == ["keep"])
    }

    @Test func clearingTheHistoryDeletesEveryRecording() async throws {
        let rig = try makeRig()
        _ = record(rig, "one")
        _ = record(rig, "two")
        await rig.store.settleRecordingWrites()
        #expect(try rig.recordingNames().count == 2)

        await rig.store.deleteAll()

        #expect(try rig.recordingNames().isEmpty)
        #expect(try rig.entries().isEmpty)
    }

    @Test func clearingTheHistoryReportsTheFreedSpaceOnlyOnceTheFilesAreGone() async throws {
        let rig = try makeRig()
        _ = record(rig, "one")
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
        let rig = try makeRig()
        try FileManager.default.createDirectory(at: rig.files.directory, withIntermediateDirectories: true)
        for index in 0 ..< 2000 {
            let name = String(format: "1800000000-%08X-0000-0000-0000-000000000000.m4a", index)
            try Data([1]).write(to: rig.files.directory.appending(path: name))
        }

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

    @Test func anEntryDeletedWhileItsAudioIsBeingEncodedLeavesNoFileBehind() async throws {
        let rig = try makeRig()
        let entry = record(rig)

        rig.store.delete(entry)
        await rig.store.settleRecordingWrites()

        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func turningKeepingOffWhileAnEncodeIsPendingLeavesNoFileBehind() async throws {
        let rig = try makeRig()
        let entry = record(rig)

        rig.keeps.isOn = false
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func deletingAllRecordingsKeepsTheTextAndClearsTheLinks() async throws {
        let rig = try makeRig()
        let entry = record(rig, "stays")
        await rig.store.settleRecordingWrites()
        #expect(entry.audioFileName != nil)

        rig.keeps.isOn = false
        await rig.store.deleteAllRecordings()

        #expect(entry.audioFileName == nil)
        #expect(entry.text == "stays")
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func purgeDeletesRecordingsPastSevenDaysAndForgetsTheirLinks() async throws {
        let rig = try makeRig()
        let old = record(rig, "old")
        await rig.store.settleRecordingWrites()
        rig.clock.date.addTimeInterval(5 * 24 * 60 * 60)
        let recent = record(rig, "recent")
        await rig.store.settleRecordingWrites()
        rig.clock.date.addTimeInterval(3 * 24 * 60 * 60)

        await rig.store.reconcileRecordings()

        #expect(old.audioFileName == nil)
        let recentName = try #require(recent.audioFileName)
        #expect(try rig.recordingNames() == [recentName])
        #expect(try rig.entries().count == 2)
    }

    @Test func clearingHistoryWhileAnEncodeIsPendingLeavesNoAudioBehind() async throws {
        let rig = try makeRig()
        _ = record(rig)

        await rig.store.deleteAll()
        await rig.store.settleRecordingWrites()

        #expect(try rig.entries().isEmpty)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func turningKeepingOffAndBackOnDoesNotResurrectAPendingEncode() async throws {
        let rig = try makeRig()
        let entry = record(rig)

        rig.keeps.isOn = false
        await rig.store.deleteAllRecordings()
        rig.keeps.isOn = true
        await rig.store.settleRecordingWrites()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func deletingAllRecordingsWorksEvenWhenNothingHasBeenMeasuredYet() async throws {
        let rig = try makeRig()
        let entry = record(rig)
        await rig.store.settleRecordingWrites()
        #expect(entry.audioFileName != nil)

        // The Library's "space used" figure can still read 0 here; the cleanup
        // must not depend on it.
        await rig.store.deleteAllRecordings()

        #expect(entry.audioFileName == nil)
        #expect(try rig.recordingNames().isEmpty)
    }

    @Test func reconcilingWithKeepingOffDeletesEverythingAndClearsTheLinks() async throws {
        let rig = try makeRig()
        let entry = record(rig, "recent")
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
        let rig = try makeRig()
        let linked = record(rig)
        await rig.store.settleRecordingWrites()
        let linkedName = try #require(linked.audioFileName)
        // An encode that finished just before a crash, before its link was saved.
        let orphan = try rig.files.write(audio)

        await rig.store.reconcileRecordings()

        #expect(!rig.files.contains(orphan))
        #expect(try rig.recordingNames() == [linkedName])
        #expect(linked.audioFileName == linkedName)
    }

    @Test func theOrphanSweepLeavesFilesAloneWhileAnEncodeIsInFlight() async throws {
        let rig = try makeRig()
        let pending = record(rig)
        // Stands for a finished-but-not-yet-attached file of the in-flight write.
        let inFlight = try rig.files.write(audio)

        await rig.store.deleteUnlinkedRecordings()
        #expect(rig.files.contains(inFlight))

        await rig.store.settleRecordingWrites()
        await rig.store.deleteUnlinkedRecordings()
        #expect(!rig.files.contains(inFlight))
        #expect(pending.audioFileName != nil)
    }

    @Test func aSweepThatStartsBeforeAWriteDoesNotDeleteAnythingOfIt() async throws {
        let rig = try makeRig()
        let orphan = try rig.files.write(audio)

        let sweep = Task { await rig.store.deleteUnlinkedRecordings() }
        let entry = record(rig)
        await sweep.value
        await rig.store.settleRecordingWrites()

        #expect(rig.files.contains(orphan))
        let name = try #require(entry.audioFileName)
        #expect(rig.files.contains(name))
    }

    @Test func sweepingAFolderWithManyLinkedRecordingsKeepsThemAllAndRemovesTheOrphan() async throws {
        let rig = try makeRig()
        try FileManager.default.createDirectory(at: rig.files.directory, withIntermediateDirectories: true)
        let context = rig.container.mainContext
        for index in 0 ..< 1500 {
            let name = String(format: "1800000000-%08X-0000-0000-0000-000000000000.m4a", index)
            try Data([1]).write(to: rig.files.directory.appending(path: name))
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
        let rig = try makeRig()
        let entry = record(rig, "old text")
        entry.confidenceData = Data([1])

        rig.store.replaceText(of: entry, text: "new text", rawText: "new raw", engine: "whisper")

        #expect(entry.text == "new text")
        #expect(entry.rawText == "new raw")
        #expect(entry.engine == "whisper")
        #expect(entry.confidenceData == nil)
        #expect(rig.store.textEdits == 1)
    }

    @Test func aStoreWithoutRecordingsFilesIgnoresAudio() async throws {
        let container = try ModelContainer(for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = HistoryStore(context: container.mainContext)

        let entry = store.record(text: "a", rawText: "a", targetAppBundleID: nil, duration: 1, engine: "parakeet", audio: audio)
        await store.settleRecordingWrites()
        await store.reconcileRecordings()

        #expect(entry.audioFileName == nil)
        #expect(await store.recordingsByteCount() == 0)
    }
}
