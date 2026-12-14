@testable import EchoNode
import Foundation
import SwiftData
import Testing

@MainActor
struct MeetingNotesWindowControllerTests {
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

    @Test func speakersAreSortedWithNaturalNumberOrdering() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let words = (1 ... 10).map { index in
            MeetingWord(text: "word\(index)", start: Double(index * 2), end: Double(index * 2 + 1))
        }
        let turns = (1 ... 10).map { index in
            MeetingSpeakerTurn(speaker: "raw-\(index)", start: Double(index * 2), end: Double(index * 2 + 1))
        }

        let coordinator = MeetingNotesCoordinator(
            appState: AppState(), canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: words, duration: 22) },
            releaseSpeechModel: {},
            diarize: { _, _ in turns },
            summarize: { _, _ in [] }
        )

        let controller = MeetingNotesWindowController(coordinator: coordinator, history: history)
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        #expect(controller.speakers == ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8", "S9", "S10"])
    }

    @Test func saveNamesWritesMarkdownEvenAfterHistoryEntryIsDeleted() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let coordinator = MeetingNotesCoordinator(
            appState: AppState(), canStart: { true },
            transcribe: { _ in
                MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1)
            },
            releaseSpeechModel: {},
            diarize: { _, _ in [MeetingSpeakerTurn(speaker: "raw-1", start: 0, end: 1)] },
            summarize: { _, _ in [] }
        )

        let controller = MeetingNotesWindowController(coordinator: coordinator, history: history)
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        let destination = try #require(controller.destination)
        let entries = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        let entry = try #require(entries.first)
        #expect(entry.engine == "meeting")

        history.delete(entry)
        try #expect(container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>()).isEmpty)

        controller.names["S1"] = "Alice"
        controller.saveNames()

        #expect(controller.failure == nil)
        let saved = try String(contentsOf: destination, encoding: .utf8)
        #expect(saved.contains("Alice"))
    }

    @Test func saveNamesDoesNothingWithoutResult() throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let coordinator = MeetingNotesCoordinator(
            appState: AppState(), canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [], duration: 0) },
            releaseSpeechModel: {}, diarize: { _, _ in [] }, summarize: { _, _ in [] }
        )
        let controller = MeetingNotesWindowController(coordinator: coordinator, history: history)
        controller.selectFile(audioURL)

        controller.saveNames()

        #expect(controller.destination == nil)
        #expect(controller.failure == nil)
    }
}
