import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Synchronization
import Testing

private final nonisolated class ResilienceFlag: Sendable {
    private let flag = Mutex(false)

    var value: Bool {
        get { flag.withLock { $0 } }
        set { flag.withLock { $0 = newValue } }
    }
}

private struct ResilienceSyntheticError: Error {}

private struct ResilienceFakeVAD: VoiceActivityDetecting {
    func speechRanges(in samples: [Float], whisperMode _: Bool) async throws -> [Range<Int>] {
        [0 ..< samples.count]
    }
}

private struct ResilienceNoPolishWarmup: DictationModelPrewarming {
    var isAvailable: Bool {
        false
    }

    func prewarm(recordingID _: UUID) async {}
    func discardPrewarm(recordingID _: UUID) async {}
}

private actor ResilienceStubEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    enum Mode: Sendable {
        case succeed(String)
        case fail
    }

    private var mode: Mode
    private(set) var transcribeCount = 0

    init(mode: Mode) {
        self.mode = mode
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
        _ samples: [Float], language _: DictationLanguage, terms _: [VocabularyBoostTerm], includeWordConfidence _: Bool
    ) async throws -> Transcript {
        transcribeCount += 1
        switch mode {
        case let .succeed(text):
            return Transcript(text: text)
        case .fail:
            throw ResilienceSyntheticError()
        }
    }

    func beginSession(language _: DictationLanguage, terms _: [VocabularyBoostTerm], includeWordConfidence _: Bool) async throws {}
    func appendSamples(_ samples: [Float]) async throws {}
    func finishSession() async throws -> Transcript {
        Transcript(text: "")
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
}

/// Tests lazy two-phase recovery, per-spool retry budgets & quarantine,
/// volatile-storage single-announcement + discard behavior, and History save
/// failure surfacing.
@MainActor
struct RecoveryResilienceTests {
    @MainActor
    private final class Rig {
        let directory: URL
        let recovery: RecordingRecovery
        let container: ModelContainer
        let history: HistoryStore
        let engine: ResilienceStubEngine
        let platform: FakeInsertionPlatform
        let coordinator: DictationCoordinator
        let state = AppState()
        let suiteName = "RecoveryResilienceTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        private let failSaveBox = ResilienceFlag()

        init(
            engineMode: ResilienceStubEngine.Mode,
            isPersistent: Bool = true,
            directory: URL? = nil,
            storeURL: URL? = nil
        ) throws {
            let directory = try directory ?? GeneratedAudioFile.makeDirectory()
            self.directory = directory
            recovery = RecordingRecovery(baseDirectory: directory)
            if let storeURL {
                let schema = Schema([
                    DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
                    AppOverride.self, URLOverride.self, TransformPreset.self, VocabularyTerm.self
                ])
                container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
            } else {
                container = AppDependencies.makeModelContainer(inMemory: true)
            }
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
            settings.transcriptionEngine = .parakeet
            settings.cleanupIntensity = .off
            settings.soundFeedbackEnabled = false
            settings.muteSystemAudioWhileDictating = false
            engine = ResilienceStubEngine(mode: engineMode)
            platform = FakeInsertionPlatform(frontmostBundleID: "com.example.editor")
            let failSaveBox = failSaveBox
            history = HistoryStore(
                context: container.mainContext,
                isPersistent: isPersistent,
                saveContext: { ctx in
                    if failSaveBox.value {
                        throw ResilienceSyntheticError()
                    }
                    try ctx.save()
                }
            )
            coordinator = Self.makeCoordinator(
                Inputs(
                    state: state, settings: settings, container: container, history: history,
                    recovery: recovery, directory: directory, engine: engine, platform: platform
                )
            )
        }

        private struct Inputs {
            let state: AppState
            let settings: SettingsStore
            let container: ModelContainer
            let history: HistoryStore
            let recovery: RecordingRecovery
            let directory: URL
            let engine: ResilienceStubEngine
            let platform: FakeInsertionPlatform
        }

        private static func makeCoordinator(_ inputs: Inputs) -> DictationCoordinator {
            let context = inputs.container.mainContext
            let capture = AudioCaptureService(settings: inputs.settings, recovery: inputs.recovery)
            let vocabulary = VocabularyStore(context: context)
            let overrides = AppOverrideStore(context: context)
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
                settings: inputs.settings, vad: ResilienceFakeVAD(), modelManager: manager,
                appOverrides: overrides, enhancer: enhancer, streamingController: controller,
                vocabulary: vocabulary, vocabularyBoosting: VocabularyBoostingModel()
            )
            let undo = CleanupUndoOffer(
                appState: inputs.state, undoer: CleanupUndoer(platform: inputs.platform), history: inputs.history,
                shortcut: NoOpUndoShortcut(), present: {}, dismissPill: {}, flash: { _ in }
            )
            return DictationCoordinator(
                appState: inputs.state, settings: inputs.settings, permissions: PermissionsService { (.denied, .denied) },
                hotkeys: HotkeyService(settings: inputs.settings), audio: capture,
                hud: HUDPanelController(appState: inputs.state, audio: capture, settings: inputs.settings),
                modelManager: manager, insertion: InsertionService(platform: inputs.platform), history: inputs.history,
                appOverrides: overrides, transcriber: builder, soundFeedback: SoundFeedback(settings: inputs.settings),
                systemAudioMuter: SystemAudioMuter(settings: inputs.settings), streamingController: controller,
                voiceLockModel: VoiceLockModel(),
                voiceEnrollment: VoiceEnrollmentStore(fileURL: inputs.directory.appending(path: "enrollment.f32")),
                cleanupUndo: undo,
                correctionLearner: CorrectionLearner(
                    appState: inputs.state, platform: inputs.platform, vocabulary: vocabulary,
                    lexicon: FakeLexicon(), isEnabled: { false }, isDisabled: { _, _ in false }
                ),
                languageSuggestion: LanguageSuggestionOffer(
                    appState: inputs.state, settings: inputs.settings, present: {}, dismissPill: {}, flash: { _ in }
                ),
                prewarmer: DictationPrewarmer(appState: inputs.state, polisher: ResilienceNoPolishWarmup())
            )
        }

        func setHistorySaveFailing(_ failing: Bool) {
            failSaveBox.value = failing
        }

        func seedOrphanedSpool(sampleValue: Float = 0.35) {
            let samples = Array(repeating: sampleValue, count: SpeechTrimming.minimumTranscribableSamples + 200)
            let spool = recovery.beginSpool()
            recovery.append(samples, to: spool)
            #expect(recovery.waitUntilIdle(timeout: 2))
        }

        func entries() throws -> [DictationHistoryEntry] {
            try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
        }

        isolated deinit {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    @Test func spoolQuarantinesAfterThreeTranscriptionFailuresAndStopsRetrying() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let rig = try Rig(engineMode: .fail, directory: directory)
        rig.seedOrphanedSpool()

        let reference = try #require(rig.recovery.claimPendingSpoolReferences().references.first)

        // Attempts 1 and 2 keep the spool for retry without quarantining.
        await rig.coordinator.recoverPendingSpool(reference)
        #expect(FileManager.default.fileExists(atPath: reference.url.path))
        #expect(rig.recovery.failureCount(for: reference) == 1)

        await rig.coordinator.recoverPendingSpool(reference)
        #expect(FileManager.default.fileExists(atPath: reference.url.path))
        #expect(rig.recovery.failureCount(for: reference) == 2)

        // Attempt 3 exhausts the retry budget: quarantines spool and surfaces a notice.
        await rig.coordinator.recoverPendingSpool(reference)
        #expect(!FileManager.default.fileExists(atPath: reference.url.path))
        #expect(!FileManager.default.fileExists(atPath: rig.recovery.metadataURL(for: reference.url).path))
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: rig.recovery.quarantineDirectory.path)
        #expect(quarantined == [reference.id])
        if case .recoveryFailed = rig.coordinator.lastOutcome {} else {
            Issue.record("Expected .recoveryFailed after retry budget exhausted, got \(String(describing: rig.coordinator.lastOutcome))")
        }
        #expect(rig.recovery.claimPendingSpoolReferences().references.isEmpty)
    }

    @Test func unreadableCorruptSpoolIsQuarantinedImmediatelyWithUserNotice() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let rig = try Rig(engineMode: .succeed("unused"), directory: directory)
        let validBytes = SpeechTrimming.minimumTranscribableSamples * MemoryLayout<Float>.size
        try Data(repeating: 0x2A, count: validBytes + 1).write(to: rig.recovery.spoolURL)

        let reference = try #require(rig.recovery.claimPendingSpoolReferences().references.first)
        await rig.coordinator.recoverPendingSpool(reference)

        #expect(await rig.engine.transcribeCount == 0)
        #expect(!FileManager.default.fileExists(atPath: reference.url.path))
        if case .recoveryFailed = rig.coordinator.lastOutcome {} else {
            Issue.record("Expected .recoveryFailed for corrupt spool, got \(String(describing: rig.coordinator.lastOutcome))")
        }
        #expect(rig.recovery.claimPendingSpoolReferences().references.isEmpty)
    }

    @Test func volatileStorageAnnouncesOnceAvoidsRepeatLoopAndSupportsUserDiscard() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let launchOne = try Rig(engineMode: .succeed("Volatile note"), isPersistent: false, directory: directory)
        launchOne.seedOrphanedSpool()

        let ref1 = try #require(launchOne.recovery.claimPendingSpoolReferences().references.first)
        await launchOne.coordinator.recoverPendingSpool(ref1)

        #expect(await launchOne.engine.transcribeCount == 1)
        #expect(try launchOne.entries().map(\.text) == ["Volatile note."])
        #expect(FileManager.default.fileExists(atPath: ref1.url.path))
        #expect(launchOne.coordinator.pendingVolatileRecoveries == [ref1])

        // Second volatile launch skips re-transcribing but still offers discard.
        let launchTwo = try Rig(engineMode: .succeed("Should not repeat"), isPersistent: false, directory: directory)
        let ref2 = try #require(launchTwo.recovery.claimPendingSpoolReferences().references.first)
        #expect(ref2 == ref1)
        await launchTwo.coordinator.recoverPendingSpool(ref2)

        #expect(await launchTwo.engine.transcribeCount == 0)
        #expect(launchTwo.coordinator.pendingVolatileRecoveries == [ref2])

        // User explicitly discards the retained volatile spool.
        launchTwo.coordinator.discardPendingVolatileRecoveries()
        #expect(launchTwo.coordinator.pendingVolatileRecoveries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: ref2.url.path))
        #expect(!FileManager.default.fileExists(atPath: launchTwo.recovery.metadataURL(for: ref2.url).path))
        #expect(launchTwo.recovery.claimPendingSpoolReferences().references.isEmpty)
    }

    @Test func volatileSpoolStillRecoversDurablyOncePersistentStorageReturns() async throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let storeURL = directory.appending(path: "history.store", directoryHint: .notDirectory)

        let volatileLaunch = try Rig(engineMode: .succeed("Saved later"), isPersistent: false, directory: directory)
        volatileLaunch.seedOrphanedSpool()
        let ref = try #require(volatileLaunch.recovery.claimPendingSpoolReferences().references.first)
        await volatileLaunch.coordinator.recoverPendingSpool(ref)
        #expect(FileManager.default.fileExists(atPath: ref.url.path))

        // Next launch has persistent storage back: recovers durably and removes spool + metadata.
        let persistentLaunch = try Rig(
            engineMode: .succeed("Saved later"), isPersistent: true, directory: directory, storeURL: storeURL
        )
        let persistentRef = try #require(persistentLaunch.recovery.claimPendingSpoolReferences().references.first)
        await persistentLaunch.coordinator.recoverPendingSpool(persistentRef)

        #expect(try persistentLaunch.entries().map(\.text) == ["Saved later."])
        #expect(!FileManager.default.fileExists(atPath: persistentRef.url.path))
        #expect(!FileManager.default.fileExists(atPath: persistentLaunch.recovery.metadataURL(for: persistentRef.url).path))
    }

    @Test func insertAndRecordSurfacesHistorySaveFailureWhileKeepingInsertedText() async throws {
        let rig = try Rig(engineMode: .succeed("unused"))
        rig.setHistorySaveFailing(true)

        let capture = CapturedDictation(
            transcript: "Keep this text.", rawTranscript: "keep this text", duration: 1.2,
            shouldPressEnter: false, engine: .parakeet, tokenTimings: nil
        )
        let element = AXUIElementCreateSystemWide()
        rig.platform.focusedElementValue = element
        let destination = InsertionDestination(bundleID: "com.example.editor", url: nil, element: element, ownApp: nil)

        let report = await rig.coordinator.insertAndRecord(capture, to: destination, audio: [])
        #expect(report.delivered)
        #expect(rig.platform.accessibilityWrites == ["Keep this text."])
        #expect(report.flash == .historySaveFailed)

        // When both insertion and History save fail, report both truthfully.
        rig.platform.accessibilityAccepts = false
        rig.platform.keyPressSucceeds = false
        let failedBoth = await rig.coordinator.insertAndRecord(capture, to: destination, audio: [])
        #expect(!failedBoth.delivered)
        #expect(failedBoth.flash == .insertionAndHistorySaveFailed)
    }
}
