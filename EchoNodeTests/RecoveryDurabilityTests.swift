@testable import EchoNode
import Foundation
import SwiftData
import Synchronization
import Testing

private final nonisolated class RecoveryAtomicFlag: Sendable {
    private let flag = Mutex(false)

    var value: Bool {
        get { flag.withLock { $0 } }
        set { flag.withLock { $0 = newValue } }
    }
}

private struct RecoverySyntheticFailure: Error {}

private struct RecoveryFakeVAD: VoiceActivityDetecting {
    let speechPresent: Bool

    func speechRanges(in samples: [Float], whisperMode _: Bool) async throws -> [Range<Int>] {
        speechPresent ? [0 ..< samples.count] : []
    }
}

private struct RecoveryNoPolishWarmup: DictationModelPrewarming {
    var isAvailable: Bool {
        false
    }

    func prewarm(recordingID _: UUID) async {}
    func discardPrewarm(recordingID _: UUID) async {}
}

private actor RecoveryStubEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private var mode: Mode
    private(set) var transcribeCount = 0

    enum Mode: Sendable {
        case succeed(String)
        case succeedSequence([String])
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
        transcribeCount += 1
        switch mode {
        case let .succeed(text):
            return Transcript(text: text)
        case var .succeedSequence(queue):
            let next = queue.isEmpty ? "" : queue.removeFirst()
            mode = .succeedSequence(queue)
            return Transcript(text: next)
        case .fail:
            throw RecoverySyntheticFailure()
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

/// End-to-end crash-recovery durability tests through `DictationCoordinator`:
/// verifies that claimed recovery spools survive transient transcription
/// failures, cancellation, volatile storage, and failed History saves, are
/// deduplicated across crash-between-save-and-unlink, and handle multiple
/// orphaned spools independently.
@MainActor
struct RecoveryDurabilityTests {
    @MainActor
    private final class Rig {
        let directory: URL
        let recovery: RecordingRecovery
        let container: ModelContainer
        let history: HistoryStore
        let engine: RecoveryStubEngine
        let coordinator: DictationCoordinator
        let state = AppState()
        let suiteName = "RecoveryDurabilityTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        private let failHistorySaveBox = RecoveryAtomicFlag()
        private let failUnlinkBox = RecoveryAtomicFlag()

        init(engineMode: RecoveryStubEngine.Mode, speechPresent: Bool = true, isPersistent: Bool = true) throws {
            directory = try GeneratedAudioFile.makeDirectory()
            let failUnlinkBox = failUnlinkBox
            recovery = RecordingRecovery(
                baseDirectory: directory,
                removeClaimedFile: { url in
                    if failUnlinkBox.value {
                        throw RecoverySyntheticFailure()
                    }
                    try FileManager.default.removeItem(at: url)
                }
            )
            container = AppDependencies.makeModelContainer(inMemory: true)
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
            settings.transcriptionEngine = .parakeet
            settings.cleanupIntensity = .off
            settings.soundFeedbackEnabled = false
            settings.muteSystemAudioWhileDictating = false
            let engine = RecoveryStubEngine(mode: engineMode)
            self.engine = engine

            let failSaveBox = failHistorySaveBox
            let history = HistoryStore(
                context: container.mainContext,
                isPersistent: isPersistent,
                saveContext: { ctx in
                    if failSaveBox.value {
                        throw RecoverySyntheticFailure()
                    }
                    try ctx.save()
                }
            )
            self.history = history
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
            let engine: RecoveryStubEngine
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
                settings: inputs.settings, vad: RecoveryFakeVAD(speechPresent: inputs.speechPresent), modelManager: manager,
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
                prewarmer: DictationPrewarmer(appState: inputs.state, polisher: RecoveryNoPolishWarmup())
            )
        }

        func setHistorySaveFailing(_ failing: Bool) {
            failHistorySaveBox.value = failing
        }

        func setClaimedUnlinkFailing(_ failing: Bool) {
            failUnlinkBox.value = failing
        }

        func seedOrphanedSpool(sampleValue: Float = 0.35) -> [Float] {
            let samples = Array(repeating: sampleValue, count: SpeechTrimming.minimumTranscribableSamples + 200)
            let spool = recovery.beginSpool()
            recovery.append(samples, to: spool)
            #expect(recovery.waitUntilIdle(timeout: 2))
            return samples
        }

        func entries() throws -> [DictationHistoryEntry] {
            try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        }

        isolated deinit {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    @Test func transientRecoveryFailureKeepsClaimedSpoolAndNextLaunchRecoversOnceWithoutDuplication() async throws {
        let rig = try Rig(engineMode: .fail)
        let samples = rig.seedOrphanedSpool()

        let firstClaim = try #require(rig.recovery.claimOrphanedRecording())
        #expect(firstClaim.samples == samples)
        await rig.coordinator.recoverPendingRecording(firstClaim)

        #expect(try rig.entries().isEmpty)
        #expect(FileManager.default.fileExists(atPath: firstClaim.url.path))

        await rig.engine.setMode(.succeed("Recovered after transient failure"))
        let relaunchedRecovery = RecordingRecovery(baseDirectory: rig.directory)
        let secondClaim = try #require(relaunchedRecovery.claimOrphanedRecording())
        #expect(secondClaim.samples == samples)
        await rig.coordinator.recoverPendingRecording(secondClaim)

        let saved = try rig.entries()
        #expect(saved.map(\.text) == ["Recovered after transient failure."])
        #expect(saved.first?.recoveryID == secondClaim.id)
        #expect(!FileManager.default.fileExists(atPath: secondClaim.url.path))
        #expect(relaunchedRecovery.claimOrphanedRecordings().isEmpty)
    }

    @Test func volatileStorageSavePreservesClaimedSpoolForNextPersistentLaunch() async throws {
        let rig = try Rig(engineMode: .succeed("Saved while volatile"), isPersistent: false)
        _ = rig.seedOrphanedSpool()

        let claimed = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(claimed)

        #expect(try rig.entries().map(\.text) == ["Saved while volatile."])
        #expect(FileManager.default.fileExists(atPath: claimed.url.path), "volatile save must keep claimed spool on disk")
    }

    @Test func unlinkFailureAfterSaveDeduplicatesAndCleansUpOnSecondLaunch() async throws {
        let rig = try Rig(engineMode: .succeed("Saved before unlink failed"))
        _ = rig.seedOrphanedSpool()
        rig.setClaimedUnlinkFailing(true)

        // Launch 1: commits History row with `recoveryID`, but unlink fails so the claimed file stays on disk.
        let firstClaim = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(firstClaim)

        #expect(try rig.entries().map(\.text) == ["Saved before unlink failed."])
        #expect(FileManager.default.fileExists(atPath: firstClaim.url.path))
        #expect(await rig.engine.transcribeCount == 1)

        // Launch 2: recognizes `recoveryID` already exists, cleans up the leftover file without re-transcribing or duplicating.
        rig.setClaimedUnlinkFailing(false)
        let secondClaim = try #require(rig.recovery.claimOrphanedRecording())
        #expect(secondClaim.id == firstClaim.id)
        await rig.coordinator.recoverPendingRecording(secondClaim)

        #expect(try rig.entries().map(\.text) == ["Saved before unlink failed."])
        #expect(!FileManager.default.fileExists(atPath: secondClaim.url.path))
        #expect(await rig.engine.transcribeCount == 1, "already-saved recovery spool skips redundant transcription")
    }

    @Test func bothPriorClaimedSpoolAndNewerOrphanAreRecoveredIndependently() async throws {
        let rig = try Rig(engineMode: .succeedSequence(["First orphan", "Second orphan"]))
        _ = rig.seedOrphanedSpool(sampleValue: 0.2)
        let priorClaim = try #require(rig.recovery.claimOrphanedRecording())
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: priorClaim.url.path
        )

        // A second recording also crashes before the first claimed file is acknowledged.
        _ = rig.seedOrphanedSpool(sampleValue: 0.6)

        let relaunched = RecordingRecovery(baseDirectory: rig.directory)
        let claimed = relaunched.claimOrphanedRecordings()
        #expect(claimed.count == 2)
        for item in claimed {
            await rig.coordinator.recoverPendingRecording(item)
        }

        let entries = try rig.entries()
        #expect(entries.map(\.text) == ["First orphan.", "Second orphan."])
        #expect(Set(entries.compactMap(\.recoveryID)) == Set(claimed.map(\.id)))
        #expect(relaunched.claimOrphanedRecordings().isEmpty)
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
        #expect(FileManager.default.fileExists(atPath: claimed.url.path))
    }

    @Test func failedHistorySaveKeepsClaimedSpoolIntactForRetry() async throws {
        let rig = try Rig(engineMode: .succeed("Must not lose this"))
        _ = rig.seedOrphanedSpool()
        rig.setHistorySaveFailing(true)

        let claimed = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(claimed)

        #expect(!rig.history.lastSaveSucceeded)
        #expect(try rig.entries().isEmpty)
        #expect(FileManager.default.fileExists(atPath: claimed.url.path))
    }

    @Test func confirmedSilenceAcknowledgesAndRemovesClaimedSpool() async throws {
        let rig = try Rig(engineMode: .succeed("unused"), speechPresent: false)
        _ = rig.seedOrphanedSpool()

        let claimed = try #require(rig.recovery.claimOrphanedRecording())
        await rig.coordinator.recoverPendingRecording(claimed)

        #expect(try rig.entries().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: claimed.url.path))
    }
}
