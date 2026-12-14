@testable import EchoNode
import Foundation
import SwiftData
import Synchronization
import Testing

/// End-to-end crash-recovery durability tests through `DictationCoordinator`:
/// verifies that a claimed recovery spool survives transient transcription
/// failures, cancellation, and failed History saves, and is acknowledged only
/// after durable History persistence (or confirmed silence) without duplication.
@MainActor
struct RecoveryDurabilityTests {
    private struct SyntheticFailure: Error {}

    private struct FakeVAD: VoiceActivityDetecting {
        let speechPresent: Bool

        func speechRanges(in samples: [Float], whisperMode _: Bool) async throws -> [Range<Int>] {
            speechPresent ? [0 ..< samples.count] : []
        }
    }

    private struct NoPolishWarmup: DictationModelPrewarming {
        var isAvailable: Bool {
            false
        }

        func prewarm(recordingID _: UUID) async {}
        func discardPrewarm(recordingID _: UUID) async {}
    }

    private actor StubEngine: TranscriptionEngine, StreamingTranscriptionEngine {
        private var mode: Mode

        enum Mode: Sendable {
            case succeed(String)
            case fail
            case blockUntilCancelled
        }

        init(mode: Mode) {
            self.mode = mode
        }

        func setMode(_ next: Mode) {
            mode = next
        }

        var isReady: Bool {
            true
        }

        var modelDirectory: URL? {
            nil
        }

        func prepare(progress _: @escaping @Sendable (Double) -> Void) async throws {}
        func removeDownload(knownDirectory _: URL?) async throws {}

        func transcribe(
            _ samples: [Float],
            language _: DictationLanguage,
            terms _: [VocabularyBoostTerm],
            includeWordConfidence _: Bool
        ) async throws -> Transcript {
            switch mode {
            case let .succeed(text):
                return Transcript(text: text)
            case .fail:
                throw SyntheticFailure()
            case .blockUntilCancelled:
                try await Task.sleep(for: .seconds(60))
                return Transcript(text: "never")
            }
        }

        func beginSession(language _: DictationLanguage, terms _: [VocabularyBoostTerm], includeWordConfidence _: Bool) async throws {}
        func appendSamples(_ samples: [Float]) async throws {}
        func finishSession() async throws -> Transcript {
            Transcript(text: "")
        }

        func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
    }

    @MainActor
    private final class Rig {
        let directory: URL
        let recovery: RecordingRecovery
        let container: ModelContainer
        let history: HistoryStore
        let engine: StubEngine
        let coordinator: DictationCoordinator
        let state = AppState()
        let suiteName = "RecoveryDurabilityTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        var failHistorySave = false

        init(engineMode: StubEngine.Mode, speechPresent: Bool = true) throws {
            directory = try GeneratedAudioFile.makeDirectory()
            recovery = RecordingRecovery(baseDirectory: directory)
            container = AppDependencies.makeModelContainer(inMemory: true)
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
            settings.transcriptionEngine = .parakeet
            settings.cleanupIntensity = .off
            settings.soundFeedbackEnabled = false
            settings.muteSystemAudioWhileDictating = false
            let engine = StubEngine(mode: engineMode)
            self.engine = engine

            let failBox = Mutex(false)
            let history = HistoryStore(
                context: container.mainContext,
                saveContext: { ctx in
                    if failBox.withLock({ $0 }) {
                        throw SyntheticFailure()
                    }
                    try ctx.save()
                }
            )
            self.history = history
            setFailHistorySave = { fail in failBox.withLock { $0 = fail } }
            coordinator = Self.makeCoordinator(
                CoordinatorInputs(
                    state: state, settings: settings, container: container, history: history,
                    recovery: recovery, directory: directory, engine: engine, speechPresent: speechPresent
                )
            )
        }

        private struct CoordinatorInputs {
            let state: AppState
            let settings: SettingsStore
            let container: ModelContainer
            let history: HistoryStore
            let recovery: RecordingRecovery
            let directory: URL
            let engine: StubEngine
            let speechPresent: Bool
        }

        private static func makeCoordinator(_ inputs: CoordinatorInputs) -> DictationCoordinator {
            let context = inputs.container.mainContext
            let capture = AudioCaptureService(settings: inputs.settings, recovery: inputs.recovery)
            let vocabulary = VocabularyStore(context: context)
            let overrides = AppOverrideStore(context: context)
            let platform = FakeInsertionPlatform()
            let manager = ModelManager(
                settings: inputs.settings, parakeet: inputs.engine, parakeetUltra: inputs.engine,
                whisper: inputs.engine, nemotronStreaming: inputs.engine, appleSpeech: inputs.engine
            )
            let controller = StreamingDictationController(
                engines: [.nemotronStreaming: inputs.engine], appState: inputs.state, prepare: { _ in true }
            )
            let enhancer = DictationEnhancer(
                dictionary: DictionaryStore(context: context), snippets: SnippetStore(context: context),
                appCategories: AppCategoryStore(context: context), settings: inputs.settings,
                polisher: FoundationModelsPolisher(), translator: DictationTranslator()
            )
            let builder = DictationOutcomeBuilder(
                settings: inputs.settings, vad: FakeVAD(speechPresent: inputs.speechPresent), modelManager: manager,
                appOverrides: overrides, enhancer: enhancer, streamingController: controller,
                vocabulary: vocabulary, vocabularyBoosting: VocabularyBoostingModel()
            )
            let undo = CleanupUndoOffer(
                appState: inputs.state, undoer: CleanupUndoer(platform: platform), history: inputs.history,
                shortcut: NoOpUndoShortcut(), present: {}, dismissPill: {}, flash: { _ in }
            )
            return DictationCoordinator(
                appState: inputs.state, settings: inputs.settings, permissions: PermissionsService { (.denied, .denied) },
                hotkeys: HotkeyService(settings: inputs.settings), audio: capture,
                hud: HUDPanelController(appState: inputs.state, audio: capture, settings: inputs.settings),
                modelManager: manager, insertion: InsertionService(platform: platform), history: inputs.history,
                appOverrides: overrides, transcriber: builder, soundFeedback: SoundFeedback(settings: inputs.settings),
                systemAudioMuter: SystemAudioMuter(settings: inputs.settings), streamingController: controller,
                voiceLockModel: VoiceLockModel(),
                voiceEnrollment: VoiceEnrollmentStore(fileURL: inputs.directory.appending(path: "enrollment.f32")),
                cleanupUndo: undo,
                correctionLearner: CorrectionLearner(
                    appState: inputs.state, platform: platform, vocabulary: vocabulary,
                    lexicon: FakeLexicon(), isEnabled: { false }, isDisabled: { _, _ in false }
                ),
                languageSuggestion: LanguageSuggestionOffer(
                    appState: inputs.state, settings: inputs.settings, present: {}, dismissPill: {}, flash: { _ in }
                ),
                prewarmer: DictationPrewarmer(appState: inputs.state, polisher: NoPolishWarmup())
            )
        }

        private let setFailHistorySave: (Bool) -> Void

        func setHistorySaveFailing(_ failing: Bool) {
            failHistorySave = failing
            setFailHistorySave(failing)
        }

        func seedOrphanedSpool() -> [Float] {
            let samples = Array(repeating: Float(0.35), count: SpeechTrimming.minimumTranscribableSamples + 200)
            let spool = recovery.beginSpool()
            recovery.append(samples, to: spool)
            #expect(recovery.waitUntilIdle(timeout: 2))
            return samples
        }

        func entries() throws -> [DictationHistoryEntry] {
            try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        }

        isolated deinit {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    @Test func transientRecoveryFailureKeepsClaimedSpoolAndNextLaunchRecoversOnceWithoutDuplication() async throws {
        let rig = try Rig(engineMode: .fail)
        let samples = rig.seedOrphanedSpool()

        // First launch: claims spool, transcription fails transiently -> claimed file MUST stay on disk.
        let firstClaim = try #require(rig.recovery.claimOrphanedRecording())
        #expect(firstClaim.samples == samples)
        await rig.coordinator.recoverPendingRecording(firstClaim)

        #expect(try rig.entries().isEmpty)
        #expect(FileManager.default.fileExists(atPath: rig.recovery.claimedURL.path))

        // Second launch: claims the surviving file, transcription succeeds -> saved to History and unlinked.
        await rig.engine.setMode(.succeed("Recovered after transient failure"))
        let relaunchedRecovery = RecordingRecovery(baseDirectory: rig.directory)
        let secondClaim = try #require(relaunchedRecovery.claimOrphanedRecording())
        #expect(secondClaim.samples == samples)
        await rig.coordinator.recoverPendingRecording(secondClaim)

        #expect(try rig.entries().map(\.text) == ["Recovered after transient failure."])
        #expect(!FileManager.default.fileExists(atPath: relaunchedRecovery.claimedURL.path))

        // Third launch: nothing left to recover, so no duplicate History row is ever created.
        #expect(relaunchedRecovery.claimOrphanedRecording() == nil)
    }

    @Test func cancelledRecoveryKeepsClaimedSpoolIntactForNextLaunch() async throws {
        let rig = try Rig(engineMode: .blockUntilCancelled)
        _ = rig.seedOrphanedSpool()
        let claimed = try #require(rig.recovery.claimOrphanedRecording())

        let task = Task {
            await rig.coordinator.recoverPendingRecording(claimed)
        }
        for _ in 0 ..< 100 where rig.state.phase != .recoveringRecording {
            try? await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        await task.value

        #expect(rig.state.phase == .idle)
        #expect(try rig.entries().isEmpty)
        #expect(FileManager.default.fileExists(atPath: rig.recovery.claimedURL.path))
    }

    @Test func failedHistorySaveKeepsClaimedSpoolIntactForRetry() async throws {
        let rig = try Rig(engineMode: .succeed("Must not lose this"))
        _ = rig.seedOrphanedSpool()
        rig.setHistorySaveFailing(true)

        let claimed = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(claimed)

        #expect(!rig.history.lastSaveSucceeded)
        #expect(try rig.entries().isEmpty)
        #expect(FileManager.default.fileExists(atPath: rig.recovery.claimedURL.path))
    }

    @Test func confirmedSilenceAcknowledgesAndRemovesClaimedSpool() async throws {
        let rig = try Rig(engineMode: .succeed("unused"), speechPresent: false)
        _ = rig.seedOrphanedSpool()

        let claimed = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(claimed)

        #expect(try rig.entries().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rig.recovery.claimedURL.path))
    }
}
