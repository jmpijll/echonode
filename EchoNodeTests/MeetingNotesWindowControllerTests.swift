@testable import EchoNode
import Foundation
import SwiftData
import Synchronization
import Testing

/// A Markdown exporter whose first write is held open, so a test can restart a
/// meeting (or click Save) while a previous export is still in flight.
private actor HeldExporter: MeetingNotesExporting {
    private let gate = TestGate()
    /// Writes that were entered; the first one holds.
    private(set) var writeStarts = 0
    /// Writes that finished.
    private(set) var writeCount = 0

    func waitUntilTheFirstExportIsHeld() async {
        await gate.waitUntilArrived()
    }

    func releaseTheFirstExport() async {
        await gate.open()
    }

    func writeNew(_ text: String, beside source: URL) async throws -> URL {
        writeStarts += 1
        if writeStarts == 1 {
            await gate.arrive()
        }
        writeCount += 1
        return source.deletingPathExtension().appendingPathExtension("md")
    }

    func write(_ text: String, to destination: URL) async throws {
        writeCount += 1
    }
}

/// Fails its first Markdown write, then succeeds — models a volume that was
/// briefly unavailable, so a retry can be checked.
private actor FlakyExporter: MeetingNotesExporting {
    private(set) var calls = 0

    func writeNew(_ text: String, beside source: URL) async throws -> URL {
        calls += 1
        guard calls > 1 else { throw CocoaError(.fileWriteNoPermission) }
        return source.deletingPathExtension().appendingPathExtension("md")
    }

    func write(_ text: String, to destination: URL) async throws {}
}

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

    /// An audio path whose directory does not exist, so the Markdown export fails.
    private func makeUnwritableAudioURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("EchoNodeMeetingTests-missing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("meeting.wav")
    }

    private func makeCoordinator(
        words: [MeetingWord] = [MeetingWord(text: "hello", start: 0, end: 1)],
        turns: [MeetingSpeakerTurn] = [MeetingSpeakerTurn(speaker: "raw-1", start: 0, end: 1)],
        summarize: @escaping MeetingNotesCoordinator.Summarize = { _, _ in [] }
    ) -> MeetingNotesCoordinator {
        MeetingNotesCoordinator(
            appState: AppState(), canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: words, duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in turns },
            summarize: summarize
        )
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

        let coordinator = makeCoordinator(words: words, turns: turns)
        let controller = MeetingNotesWindowController(coordinator: coordinator, history: history)
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        #expect(controller.speakers == ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8", "S9", "S10"])
    }

    @Test func saveWritesMarkdownEvenAfterTheHistoryEntryIsDeleted() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(coordinator: makeCoordinator(), history: history)
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        let destination = try #require(controller.savedDestination)
        let entries = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        let entry = try #require(entries.first)
        #expect(entry.engine == "meeting")

        history.delete(entry)
        try #expect(container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>()).isEmpty)

        controller.names["S1"] = "Alice"
        await controller.save()

        #expect(!controller.saveFailed)
        let saved = try String(contentsOf: destination, encoding: .utf8)
        #expect(saved.contains("Alice"))
    }

    @Test func saveDoesNothingWithoutResult() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(coordinator: makeCoordinator(), history: history)
        controller.selectFile(audioURL)

        await controller.save()

        #expect(controller.savedDestination == nil)
        #expect(!controller.saveFailed)
        #expect(controller.failure == nil)
    }

    /// No speakers still means a transcript to save: the first export failing is
    /// recoverable, because the retry is available even with no speaker rows.
    @Test func aMeetingWithoutSpeakersCanStillRetryItsExport() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = FlakyExporter()
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(turns: []),
            history: history, exporter: exporter
        )
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()
        #expect(controller.speakers.isEmpty)
        #expect(controller.saveFailed)
        #expect(controller.savedDestination == nil)

        await controller.save()

        #expect(!controller.saveFailed)
        #expect(controller.savedDestination?.lastPathComponent == "sync.md")
        #expect(controller.warning == nil)
    }

    @Test func aFailedExportNeverClaimsTheSpeakerTranscriptWasSaved() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(summarize: { _, _ in throw MeetingNotesError.unavailable }), history: history
        )
        controller.includeNotes = true
        controller.selectFile(makeUnwritableAudioURL())
        controller.start()
        await controller.waitUntilFinished()

        #expect(controller.saveFailed)
        #expect(controller.savedDestination == nil)
        let savedClaim = String(localized: "Draft notes could not be generated. The speaker transcript was saved.")
        let truthfulClaim = String(
            localized: "Draft notes could not be generated, and the Markdown file could not be saved. Copy the transcript below."
        )
        #expect(controller.warning != savedClaim)
        #expect(controller.warning == truthfulClaim)
    }

    @Test func anExportFailureWithGoodNotesIsStillReported() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let controller = MeetingNotesWindowController(coordinator: makeCoordinator(), history: history)
        controller.includeNotes = true
        controller.selectFile(makeUnwritableAudioURL())
        controller.start()
        await controller.waitUntilFinished()

        #expect(controller.saveFailed)
        #expect(controller.warning == String(localized: "The speaker transcript is ready, but the Markdown file could not be saved."))
        // The retry stays available: the window never claims a save it did not do.
        await controller.save()
        #expect(controller.saveFailed)
    }

    /// While the automatic export is still writing, a failed note must not claim
    /// the transcript was saved and a click must not start a second write.
    @Test func aClickDuringTheAutomaticExportIsRefusedAndNothingClaimsSavedYet() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = HeldExporter()
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(
            coordinator: makeCoordinator(summarize: { _, _ in throw MeetingNotesError.unavailable }),
            history: history, exporter: exporter
        )
        controller.includeNotes = true
        controller.selectFile(audioURL)
        controller.start()
        await exporter.waitUntilTheFirstExportIsHeld()

        #expect(controller.isSaving)
        #expect(controller.savedDestination == nil)
        #expect(!controller.saveFailed)
        #expect(
            controller.warning
                == String(localized: "Draft notes could not be generated. The speaker transcript is ready below.")
        )

        await controller.save()
        #expect(await exporter.writeStarts == 1)

        await exporter.releaseTheFirstExport()
        await controller.waitUntilFinished()
        #expect(await exporter.writeCount == 1)
        #expect(!controller.isSaving)
        #expect(!controller.saveFailed)
        #expect(controller.savedDestination != nil)
        #expect(
            controller.warning
                == String(localized: "Draft notes could not be generated. The speaker transcript was saved.")
        )

        // A later save overwrites that same file instead of creating a sibling.
        controller.names["S1"] = "Alice"
        await controller.save()
        #expect(await exporter.writeCount == 2)
        #expect(controller.savedDestination?.lastPathComponent == "sync.md")
    }

    /// Restarting a meeting while the previous run's export is still in flight
    /// must never publish that run's speakers or destination.
    @Test func aRestartedMeetingNeverPublishesTheEarlierRunsOutput() async throws {
        let container = try makeContainer()
        let history = HistoryStore(context: container.mainContext)
        let exporter = HeldExporter()
        let firstURL = try makeTempAudioURL()
        let secondURL = firstURL.deletingLastPathComponent().appendingPathComponent("second.wav")
        defer { try? FileManager.default.removeItem(at: firstURL.deletingLastPathComponent()) }

        var runs = 0
        let coordinator = MeetingNotesCoordinator(
            appState: AppState(), canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in
                runs += 1
                return runs == 1 ? [MeetingSpeakerTurn(speaker: "raw-1", start: 0, end: 1)] : []
            },
            summarize: { _, _ in [] }
        )
        let controller = MeetingNotesWindowController(coordinator: coordinator, history: history, exporter: exporter)
        controller.includeNotes = false
        controller.selectFile(firstURL)
        controller.start()
        await exporter.waitUntilTheFirstExportIsHeld()
        #expect(controller.speakers == ["S1"])
        #expect(controller.isSaving)

        // Restart while the first run's export is still in flight. The new run's
        // controls are never disabled by the pending write of the old one.
        controller.selectFile(secondURL)
        controller.start()
        #expect(!controller.isSaving)

        // Release the earlier run's held export, then await every publication —
        // no polling for a write counter.
        await exporter.releaseTheFirstExport()
        await controller.waitUntilFinished()
        #expect(await exporter.writeCount == 2)
        #expect(controller.savedDestination?.lastPathComponent == "second.md")
        #expect(controller.speakers.isEmpty)
        #expect(controller.names.isEmpty)
        #expect(!controller.isSaving)
        #expect(controller.activePublicationTaskCount == 0)
    }

    @Test func historySaveFailureIsSurfacedAndClearedOnRetrySave() async throws {
        struct SyntheticHistorySaveError: Error {}
        let shouldFailSave = Mutex(true)
        let container = try makeContainer()
        let history = HistoryStore(
            context: container.mainContext,
            saveContext: { ctx in
                if shouldFailSave.withLock({ $0 }) {
                    throw SyntheticHistorySaveError()
                }
                try ctx.save()
            }
        )
        let audioURL = try makeTempAudioURL()
        defer { try? FileManager.default.removeItem(at: audioURL.deletingLastPathComponent()) }

        let controller = MeetingNotesWindowController(coordinator: makeCoordinator(), history: history)
        controller.includeNotes = false
        controller.selectFile(audioURL)
        controller.start()
        await controller.waitUntilFinished()

        #expect(controller.savedDestination != nil)
        #expect(!controller.saveFailed)
        #expect(controller.historySaveFailed)
        #expect(controller.warning != nil)
        #expect(controller.activePublicationTaskCount == 0)

        shouldFailSave.withLock { $0 = false }
        await controller.save()

        #expect(!controller.historySaveFailed)
        #expect(controller.warning == nil)
        let entries = try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.engine == "meeting")
    }
}
