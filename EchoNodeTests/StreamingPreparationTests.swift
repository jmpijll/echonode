@testable import EchoNode
import Foundation
import SwiftData
import Testing

private actor PreparationEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private let beginGate: AttemptGate?
    private(set) var events: [String] = []

    init(beginGate: AttemptGate? = nil) {
        self.beginGate = beginGate
    }

    private(set) var begins = 0
    private(set) var finishes = 0
    var isReady: Bool {
        true
    }

    var modelDirectory: URL? {
        nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}
    func removeDownload(knownDirectory: URL?) async throws {}
    func transcribe(
        _ samples: [Float],
        language: DictationLanguage,
        terms: [VocabularyBoostTerm],
        includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "unused")
    }

    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        begins += 1
        events.append("begin")
        if begins == 1 {
            await beginGate?.wait()
        }
    }

    func appendSamples(_ samples: [Float]) async throws {}
    func finishSession() async throws -> Transcript {
        finishes += 1
        events.append("finish")
        return Transcript(text: "done")
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
}

private struct NoPolishWarmup: DictationModelPrewarming {
    var isAvailable: Bool {
        false
    }

    func prewarm(recordingID _: UUID) async {}
    func discardPrewarm(recordingID _: UUID) async {}
}

/// All storage, permission reads and capture are injected; no system capture,
/// composition-root startup, real defaults, enrollment or AX reads are used.
@MainActor private final class PreparationRig {
    let state = AppState()
    let clock = ManualClock()
    let gate = AttemptGate()
    let engine = PreparationEngine()
    let capture: CaptureRig
    let container: ModelContainer
    let defaults: UserDefaults
    let suite = "StreamingPreparationTests.\(UUID().uuidString)"
    let controller: StreamingDictationController
    let coordinator: DictationCoordinator

    init() throws {
        capture = try CaptureRig(ranking: [], connected: [])
        container = AppDependencies.makeModelContainer(inMemory: true)
        defaults = try #require(UserDefaults(suiteName: suite))
        let settings = SettingsStore(defaults: defaults)
        settings.soundFeedbackEnabled = false
        settings.muteSystemAudioWhileDictating = false
        let state = state, gate = gate
        var preparations = 0
        controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: state, clock: clock) { _ in
            preparations += 1
            if preparations == 1 {
                await gate.wait()
            }
            return true
        }
        let context = container.mainContext
        let history = HistoryStore(context: context)
        let vocabulary = VocabularyStore(context: context)
        let overrides = AppOverrideStore(context: context)
        let platform = FakeInsertionPlatform()
        let undo = CleanupUndoOffer(
            appState: state, undoer: CleanupUndoer(platform: platform), history: history, shortcut: FakeUndoShortcut(),
            present: {}, dismissPill: {}, flash: { _ in }
        )
        let manager = ModelManager(
            settings: settings,
            parakeet: engine,
            parakeetUltra: engine,
            whisper: engine,
            nemotronStreaming: engine,
            appleSpeech: engine
        )
        let enhancer = DictationEnhancer(
            dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context), settings: settings,
            polisher: FoundationModelsPolisher(), translator: DictationTranslator()
        )
        let builder = DictationOutcomeBuilder(
            settings: settings, vad: SileroVoiceActivityDetector(), modelManager: manager, appOverrides: overrides,
            enhancer: enhancer, streamingController: controller, vocabulary: vocabulary, vocabularyBoosting: VocabularyBoostingModel()
        )
        coordinator = DictationCoordinator(
            appState: state, settings: settings, permissions: PermissionsService(readStatus: { (.denied, .denied) }),
            hotkeys: HotkeyService(settings: settings), audio: capture.service,
            hud: HUDPanelController(appState: state, audio: capture.service, settings: settings), modelManager: manager,
            insertion: InsertionService(platform: platform), history: history, appOverrides: overrides, transcriber: builder,
            soundFeedback: SoundFeedback(settings: settings), systemAudioMuter: SystemAudioMuter(settings: settings),
            streamingController: controller, voiceLockModel: VoiceLockModel(),
            voiceEnrollment: VoiceEnrollmentStore(fileURL: capture.directory.appendingPathComponent("enrollment")), cleanupUndo: undo,
            correctionLearner: CorrectionLearner(
                appState: state,
                platform: platform,
                vocabulary: vocabulary,
                lexicon: FakeLexicon(),
                isEnabled: { false },
                isDisabled: { _, _ in false }
            ),
            languageSuggestion: LanguageSuggestionOffer(appState: state, settings: settings, present: {}, dismissPill: {}, flash: { _ in }),
            prewarmer: DictationPrewarmer(appState: state, polisher: NoPolishWarmup())
        )
    }

    func reserve() -> Task<Void, Never> {
        #expect(state.transition(to: .recording))
        coordinator.isDictating = true
        coordinator.dictationID = UUID()
        coordinator.activeStreamingEngine = .nemotronStreaming
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        coordinator.streamingInput = continuation
        coordinator.prepareStreamingSession(language: .auto, engine: .nemotronStreaming, input: stream, continuation: continuation)
        return coordinator.streamingBeginTask!
    }

    func cleanUp() {
        coordinator.abortIfActive()
        gate.release()
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor struct StreamingPreparationTests {
    @Test func cancelReleasesReservationWithoutWaitingAndLatePreparationCannotTouchNewDictation() async throws {
        let rig = try PreparationRig()
        defer { rig.cleanUp() }
        let first = rig.reserve()
        while !rig.gate.isWaiting {
            await Task.yield()
        }
        rig.coordinator.cancelRecording()
        #expect(rig.state.phase == .idle)
        #expect(!rig.coordinator.isDictating)
        #expect(rig.coordinator.dictationID == nil)
        await first.value // The held SDK continuation has not been resumed.
        let second = rig.reserve()
        await second.value
        let newID = rig.coordinator.dictationID
        rig.state.liveTranscript = "new attempt"
        rig.gate.release()
        await first.value
        // Joining the controller's next operation also checks its session remains usable.
        rig.coordinator.finishStreamingInput()
        let result = try await rig.controller.finish()
        #expect(result.text == "done")
        #expect(rig.coordinator.dictationID == newID)
        #expect(rig.state.phase == .recording)
        #expect(await rig.engine.begins == 1)
        #expect(await rig.engine.finishes == 1)
    }

    @Test func lateSessionCreationClosesItsOwnSessionBeforeTheNextOneStarts() async throws {
        let gate = AttemptGate()
        let engine = PreparationEngine(beginGate: gate)
        let state = AppState()
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: state) { _ in true }
        let first = Task {
            try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
        }
        while !gate.isWaiting {
            await Task.yield()
        }
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        let second = Task {
            try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
        }
        gate.release()
        _ = try await second.value
        #expect(await engine.events == ["begin", "finish", "begin"])
        _ = try await controller.finish()
        #expect(await engine.events == ["begin", "finish", "begin", "finish"])
    }

    @Test func anAlreadyCancelledBeginCannotDiscardTheNewGeneration() async throws {
        let gate = AttemptGate()
        let engine = PreparationEngine()
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState()) { _ in true }
        let cancelled = Task {
            await gate.wait()
            return try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
        }
        while !gate.isWaiting {
            await Task.yield()
        }
        cancelled.cancel()
        _ = try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
        gate.release()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(await engine.events == ["begin"])
        _ = try await controller.finish()
        #expect(await engine.events == ["begin", "finish"])
    }

    @Test func releaseWhilePreparationIsStuckFailsAtTheDeadlineAndReleasesReservation() async throws {
        let rig = try PreparationRig()
        defer { rig.cleanUp() }
        let task = rig.reserve()
        while !rig.gate.isWaiting || !rig.clock.hasSleepers {
            await Task.yield()
        }
        #expect(rig.state.transition(to: .transcribing))
        rig.coordinator.endingDictationID = rig.coordinator.dictationID
        rig.clock.advance(by: .seconds(60))
        await task.value
        #expect(rig.state.phase == .idle)
        #expect(!rig.coordinator.isDictating)
        #expect(rig.coordinator.endingDictationID == nil)
        guard case .failed = rig.coordinator.lastOutcome else { Issue.record("Expected the existing preparation failure")
            return
        }
        #expect(await rig.engine.begins == 0)
    }
}
