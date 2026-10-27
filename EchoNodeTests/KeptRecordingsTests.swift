@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
struct KeptRecordingsTests {
    private final nonisolated class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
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

        rig.store.deleteAll()

        #expect(try rig.recordingNames().isEmpty)
        #expect(try rig.entries().isEmpty)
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

        await rig.store.purgeExpiredRecordings()

        #expect(old.audioFileName == nil)
        let recentName = try #require(recent.audioFileName)
        #expect(try rig.recordingNames() == [recentName])
        #expect(try rig.entries().count == 2)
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
        await store.purgeExpiredRecordings()

        #expect(entry.audioFileName == nil)
        #expect(await store.recordingsByteCount() == 0)
    }
}
