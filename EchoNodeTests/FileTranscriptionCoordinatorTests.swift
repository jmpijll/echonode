@testable import EchoNode
import Foundation
import SwiftData
import Testing

private actor ScriptedEngine: TranscriptionEngine {
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "hello from the file")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

/// Holds a transcription open until `open()`, and returns normally afterwards
/// even if the calling task was cancelled meanwhile.
private actor GatedEngine: TranscriptionEngine {
    private(set) var hasStarted = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        hasStarted = true
        if !isOpen {
            await withCheckedContinuation { waiter = $0 }
        }
        return Transcript(text: "finished after the cancel")
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

@MainActor
struct FileTranscriptionCoordinatorTests {
    private final class Clipboard {
        var contents: [String] = []
    }

    private struct Fixture {
        let coordinator: FileTranscriptionCoordinator
        let appState: AppState
        let container: ModelContainer
        let clipboard: Clipboard
        let directory: URL

        func historyTexts() throws -> [String] {
            try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>()).map(\.text)
        }

        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        }
    }

    private func makeFixture(engine: any TranscriptionEngine = ScriptedEngine()) async throws -> Fixture {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        settings.transcriptionEngine = .parakeet
        let manager = ModelManager(
            settings: settings, parakeet: engine, parakeetUltra: ScriptedEngine(), whisper: ScriptedEngine(),
            nemotronStreaming: ScriptedEngine(), appleSpeech: ScriptedEngine()
        )
        _ = await manager.prepare(.parakeet)
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, VocabularyTerm.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let history = HistoryStore(context: container.mainContext)
        let appState = AppState()
        let clipboard = Clipboard()
        let coordinator = FileTranscriptionCoordinator(
            appState: appState, settings: settings, modelManager: manager, history: history,
            vocabulary: VocabularyStore(context: container.mainContext), vocabularyBoosting: VocabularyBoostingModel(),
            copyToClipboard: { clipboard.contents.append($0) }
        )
        return try Fixture(
            coordinator: coordinator, appState: appState, container: container,
            clipboard: clipboard, directory: GeneratedAudioFile.makeDirectory()
        )
    }

    @Test func successfulTranscriptionWritesTheSidecarRecordsHistoryAndCopiesTheText() async throws {
        let fixture = try await makeFixture()
        let url = try GeneratedAudioFile.writeTone(named: "memo.wav", in: fixture.directory, seconds: 1)

        let outcome = await fixture.coordinator.transcribeFile(at: url)

        guard case let .completed(_, .saved(savedTo), text) = outcome else {
            Issue.record("expected a saved completion, got \(outcome)")
            return
        }
        #expect(savedTo.lastPathComponent == "memo.txt")
        #expect(try String(contentsOf: savedTo, encoding: .utf8) == text)
        #expect(try fixture.historyTexts() == [text])
        #expect(fixture.clipboard.contents == [text])
        #expect(fixture.appState.phase == .idle)
    }

    @Test func unwritableDestinationStillRecordsHistoryAndReturnsTheText() async throws {
        let fixture = try await makeFixture()
        let url = try GeneratedAudioFile.writeTone(named: "memo.wav", in: fixture.directory, seconds: 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.directory.path) }

        let outcome = await fixture.coordinator.transcribeFile(at: url)

        guard case let .completed(_, .failed, text) = outcome else {
            Issue.record("expected a completion with a failed export, got \(outcome)")
            return
        }
        #expect(try fixture.historyTexts() == [text])
        #expect(fixture.clipboard.contents == [text])
        #expect(try fixture.files() == ["memo.wav"])
        #expect(fixture.appState.phase == .idle)
    }

    @Test func skippingTheSidecarLeavesNoTextFileBehind() async throws {
        let fixture = try await makeFixture()
        let url = try GeneratedAudioFile.writeTone(named: "memo.wav", in: fixture.directory, seconds: 1)

        let outcome = await fixture.coordinator.transcribeFile(at: url, writeSidecar: false)

        guard case let .completed(_, .skipped, text) = outcome else {
            Issue.record("expected a completion with the export skipped, got \(outcome)")
            return
        }
        #expect(try fixture.historyTexts() == [text])
        #expect(try fixture.files() == ["memo.wav"])
    }

    @Test func unreadableFileFailsAndReturnsToIdle() async throws {
        let fixture = try await makeFixture()
        let url = fixture.directory.appending(path: "broken.mp3", directoryHint: .notDirectory)
        try Data(repeating: 7, count: 2048).write(to: url)

        let outcome = await fixture.coordinator.transcribeFile(at: url)

        guard case .failed = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(try fixture.historyTexts().isEmpty)
        #expect(fixture.appState.phase == .idle)
    }

    @Test func cancelledTranscriptionReportsCancelledAndReturnsToIdle() async throws {
        let fixture = try await makeFixture()
        let url = try GeneratedAudioFile.writeTone(named: "long.wav", in: fixture.directory, sampleRate: 8000, seconds: 30)

        let task = Task { await fixture.coordinator.transcribeFile(at: url) }
        task.cancel()
        let outcome = await task.value

        guard case .cancelled = outcome else {
            Issue.record("expected a cancellation, got \(outcome)")
            return
        }
        #expect(try fixture.historyTexts().isEmpty)
        #expect(try fixture.files() == ["long.wav"])
        #expect(fixture.appState.phase == .idle)
    }

    @Test func cancellingDuringRecognitionCommitsNothingEvenIfTheEngineStillFinishes() async throws {
        let engine = GatedEngine()
        let fixture = try await makeFixture(engine: engine)
        let url = try GeneratedAudioFile.writeTone(named: "memo.wav", in: fixture.directory, seconds: 1)

        let task = Task { await fixture.coordinator.transcribeFile(at: url) }
        for _ in 0 ..< 400 where await !engine.hasStarted {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await engine.hasStarted)
        task.cancel()
        await engine.open()
        let outcome = await task.value

        guard case .cancelled = outcome else {
            Issue.record("expected a cancellation, got \(outcome)")
            return
        }
        #expect(try fixture.historyTexts().isEmpty)
        #expect(fixture.clipboard.contents.isEmpty)
        #expect(try fixture.files() == ["memo.wav"])
        #expect(fixture.appState.phase == .idle)
    }
}
