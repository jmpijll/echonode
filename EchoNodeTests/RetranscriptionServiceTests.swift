@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// Answers with fixed text, optionally held open until `open()`.
private actor OtherEngine: TranscriptionEngine {
    private let text: String
    private let isGated: Bool
    private var isOpen = false
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var runs = 0
    private(set) var unloads = 0
    private(set) var hasStarted = false

    init(text: String, gated: Bool = false) {
        self.text = text
        isGated = gated
    }

    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        runs += 1
        hasStarted = true
        if isGated, !isOpen {
            await withCheckedContinuation { waiter = $0 }
        }
        return Transcript(text: text)
    }

    func unload() async {
        unloads += 1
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

private actor PassThroughPolisher: DictationPolishing {
    nonisolated var isAvailable: Bool {
        true
    }

    func polish(_ text: String, context _: String?, configuration _: PolishPromptBuilder.Configuration) async -> String {
        text
    }
}

private struct SilentVAD: VoiceActivityDetecting {
    func speechRanges(in samples: [Float], whisperMode: Bool) async throws -> [Range<Int>] {
        []
    }
}

@MainActor
private final class NoTranslator: DictationTranslating {
    func translate(_: String, from _: String, to _: String) async -> String? {
        nil
    }
}

@MainActor
struct RetranscriptionServiceTests {
    private struct Rig {
        let service: RetranscriptionService
        let settings: SettingsStore
        let appState: AppState
        let history: HistoryStore
        let container: ModelContainer
        let entry: DictationHistoryEntry
    }

    private func makeRig(engine: any TranscriptionEngine, entryHasAudio: Bool = true) async throws -> Rig {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        settings.keepRecordings = true
        let appState = AppState()
        let manager = ModelManager(
            settings: settings, parakeet: OtherEngine(text: "the original engine"), parakeetUltra: OtherEngine(text: "ultra"),
            whisper: engine, nemotronStreaming: OtherEngine(text: "nemotron"), appleSpeech: OtherEngine(text: "apple"),
            isIdle: { appState.phase == .idle }
        )
        _ = await manager.prepare(.whisper)
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
            AppOverride.self, URLOverride.self, VocabularyTerm.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let directory = try GeneratedAudioFile.makeDirectory().appending(path: "Recordings", directoryHint: .isDirectory)
        let history = HistoryStore(context: context, recordings: RecordingFiles(directory: directory), keepsRecordings: { true })
        let enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context), settings: settings,
            polisher: PassThroughPolisher(), translator: NoTranslator()
        )
        let transcriber = DictationOutcomeBuilder(
            settings: settings, vad: SilentVAD(), modelManager: manager, appOverrides: AppOverrideStore(context: context),
            enhancer: enhancer,
            streamingController: StreamingDictationController(engines: [:], appState: appState, prepare: { _ in true }),
            vocabulary: VocabularyStore(context: context), vocabularyBoosting: VocabularyBoostingModel()
        )
        let samples = (0 ..< 16000).map { 0.4 * Float(sin(Double($0) / 10)) }
        let entry = history.record(
            text: "the original text", rawText: "the original text", targetAppBundleID: nil, duration: 1,
            engine: "parakeet", audio: entryHasAudio ? samples : nil
        )
        await history.settleRecordingWrites()
        let service = RetranscriptionService(appState: appState, modelManager: manager, transcriber: transcriber, history: history)
        return Rig(service: service, settings: settings, appState: appState, history: history, container: container, entry: entry)
    }

    @Test func transcribingAgainOffersTheNewTextWithoutTouchingTheEntry() async throws {
        let rig = try await makeRig(engine: OtherEngine(text: "hello from another engine"))
        defer { withExtendedLifetime(rig.container) {} }

        await rig.service.retranscribe(rig.entry, using: .whisper)

        let candidate = try #require(rig.service.candidate)
        #expect(candidate.text.localizedCaseInsensitiveContains("hello from another engine"))
        #expect(candidate.engine == .whisper)
        #expect(rig.entry.text == "the original text")
        #expect(rig.entry.engine == "parakeet")
        #expect(rig.appState.phase == .idle)
        #expect(rig.service.failureMessage == nil)
    }

    @Test func replacingTheTextIsAnExplicitStep() async throws {
        let rig = try await makeRig(engine: OtherEngine(text: "hello from another engine"))
        defer { withExtendedLifetime(rig.container) {} }
        await rig.service.retranscribe(rig.entry, using: .whisper)
        let candidate = try #require(rig.service.candidate)

        rig.service.replaceText(with: candidate)

        #expect(rig.entry.text == candidate.text)
        #expect(rig.entry.engine == TranscriptionEngineKind.whisper.rawValue)
        #expect(rig.service.candidate == nil)
    }

    @Test func itNeverRunsWhileADictationIsBusy() async throws {
        let engine = OtherEngine(text: "never")
        let rig = try await makeRig(engine: engine)
        defer { withExtendedLifetime(rig.container) {} }
        #expect(rig.appState.transition(to: .recording))

        #expect(!rig.service.canStart(using: .whisper))
        await rig.service.retranscribe(rig.entry, using: .whisper)

        #expect(await engine.runs == 0)
        #expect(rig.service.candidate == nil)
        #expect(rig.appState.phase == .recording)
    }

    @Test func itHoldsThePhaseForTheWholeRunSoNothingElseStarts() async throws {
        let engine = OtherEngine(text: "slow result", gated: true)
        let rig = try await makeRig(engine: engine)
        defer { withExtendedLifetime(rig.container) {} }

        let run = Task { await rig.service.retranscribe(rig.entry, using: .whisper) }
        while await !engine.hasStarted {
            await Task.yield()
        }

        // The main actor is free (this code is running on it) while the engine works.
        #expect(rig.appState.phase == .transcribingFile)
        #expect(!rig.appState.transition(to: .recording))
        #expect(rig.service.runningRecording == rig.entry.audioFileName)
        #expect(!rig.service.canStart(using: .whisper))

        await engine.open()
        await run.value
        #expect(rig.appState.phase == .idle)
        #expect(rig.service.runningRecording == nil)
        #expect(rig.service.candidate != nil)
    }

    @Test func aNonSelectedEngineLoadedForTheRunIsReleasedAfterwards() async throws {
        let engine = OtherEngine(text: "hello from another engine")
        let rig = try await makeRig(engine: engine)
        defer { withExtendedLifetime(rig.container) {} }
        #expect(rig.settings.transcriptionEngine != .whisper)

        await rig.service.retranscribe(rig.entry, using: .whisper)

        #expect(await engine.unloads == 1)
    }

    @Test func cancellingDuringRecognitionPublishesNothingAndIsNotAFailure() async throws {
        let engine = OtherEngine(text: "too late", gated: true)
        let rig = try await makeRig(engine: engine)
        defer { withExtendedLifetime(rig.container) {} }

        let run = Task { await rig.service.retranscribe(rig.entry, using: .whisper) }
        while await !engine.hasStarted {
            await Task.yield()
        }
        run.cancel()
        await engine.open()
        await run.value

        #expect(rig.service.candidate == nil)
        #expect(rig.service.failureMessage == nil)
        #expect(rig.appState.phase == .idle)
        #expect(rig.service.runningRecording == nil)
    }

    @Test func cancellingBeforeRecognitionNeverStartsTheEngine() async throws {
        let engine = OtherEngine(text: "never")
        let rig = try await makeRig(engine: engine)
        defer { withExtendedLifetime(rig.container) {} }

        let run = Task {
            await Task.yield()
            await rig.service.retranscribe(rig.entry, using: .whisper)
        }
        run.cancel()
        await run.value

        #expect(await engine.runs == 0)
        #expect(rig.service.candidate == nil)
        #expect(rig.service.failureMessage == nil)
        #expect(rig.appState.phase == .idle)
    }

    @Test func anEngineThatIsNotDownloadedIsNotOffered() async throws {
        let rig = try await makeRig(engine: OtherEngine(text: "x"))
        defer { withExtendedLifetime(rig.container) {} }

        #expect(!rig.service.canStart(using: .nemotronStreaming))
    }

    @Test func anEntryWithoutAudioReportsItAndLeavesThePhaseIdle() async throws {
        let engine = OtherEngine(text: "never")
        let rig = try await makeRig(engine: engine, entryHasAudio: false)
        defer { withExtendedLifetime(rig.container) {} }

        await rig.service.retranscribe(rig.entry, using: .whisper)

        #expect(rig.service.failureMessage != nil)
        #expect(rig.service.candidate == nil)
        #expect(await engine.runs == 0)
        #expect(rig.appState.phase == .idle)
    }

    @Test func aDeletedRecordingFileReportsItAndLeavesThePhaseIdle() async throws {
        let rig = try await makeRig(engine: OtherEngine(text: "x"))
        defer { withExtendedLifetime(rig.container) {} }
        rig.history.recordings?.removeAll()

        await rig.service.retranscribe(rig.entry, using: .whisper)

        #expect(rig.service.failureMessage != nil)
        #expect(rig.appState.phase == .idle)
    }
}
