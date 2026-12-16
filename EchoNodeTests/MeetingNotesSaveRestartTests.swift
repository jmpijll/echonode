@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// Holds the first overwrite of an existing file — the write behind Save Names
/// and Retry Save — so a test can look at the app while a manual save is in flight.
private actor HeldRewriteExporter: MeetingNotesExporting {
    private let gate = TestGate()
    private var rewrites = 0
    private(set) var writeCount = 0

    func waitUntilTheFirstRewriteIsHeld() async {
        await gate.waitUntilArrived()
    }

    func releaseTheFirstRewrite() async {
        await gate.open()
    }

    func writeNew(_ text: String, beside source: URL) async throws -> URL {
        writeCount += 1
        return source.deletingPathExtension().appendingPathExtension("md")
    }

    func write(_ text: String, to destination: URL) async throws {
        rewrites += 1
        if rewrites == 1 {
            await gate.arrive()
        }
        writeCount += 1
    }
}

@MainActor
struct MeetingNotesSaveRestartTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func makeTempAudioURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EchoNodeMeetingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sync.wav")
    }

    private func makeCoordinator(appState: AppState) -> MeetingNotesCoordinator {
        MeetingNotesCoordinator(
            appState: appState, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in [MeetingSpeakerTurn(speaker: "raw-1", start: 0, end: 1)] },
            summarize: { _, _ in [] }
        )
    }

    @Test func aManualSaveCountsAsPublishingUntilItsWriteFinishes() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = HeldRewriteExporter()
        let appState = AppState()
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(appState: appState), history: history, exporter: exporter
        )
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()
        #expect(appState.publicationsInFlight == 0, "the automatic publication is over")

        controller.names["S1"] = "Alice"
        let saving = Task { await controller.save() }
        await exporter.waitUntilTheFirstRewriteIsHeld()
        #expect(appState.publicationsInFlight == 1, "Save Names is writing: the app must not restart now")

        await exporter.releaseTheFirstRewrite()
        await saving.value
        #expect(appState.publicationsInFlight == 0)
        #expect(!controller.saveFailed)
    }

    @Test func aManualSaveIsRefusedOnceTheAppIsRestartingForAnUpdate() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = HeldRewriteExporter()
        let appState = AppState()
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(appState: appState), history: history, exporter: exporter
        )
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()
        let writesBefore = await exporter.writeCount

        #expect(appState.transition(to: .installingUpdate))
        await controller.save()

        #expect(await exporter.writeCount == writesBefore, "nothing is written once the restart is committed")
        #expect(controller.failure != nil, "the window says why")
        #expect(appState.publicationsInFlight == 0, "a refused save leaves the count balanced")
    }

    @Test func aSaveAfterAnAbortedInstallClearsTheRestartNotice() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = HeldRewriteExporter()
        let appState = AppState()
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(appState: appState), history: history, exporter: exporter
        )
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        #expect(appState.transition(to: .installingUpdate))
        await controller.save()
        #expect(controller.failure != nil)

        // The installer failed, so Sparkle hands the app back.
        #expect(appState.transition(to: .idle))
        let saving = Task { await controller.save() }
        await exporter.waitUntilTheFirstRewriteIsHeld()
        await exporter.releaseTheFirstRewrite()
        await saving.value

        #expect(!controller.saveFailed)
        #expect(controller.failure == nil, "the restart notice no longer applies once a save goes through")
    }
}
