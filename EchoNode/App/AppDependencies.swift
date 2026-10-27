import AppKit
import Foundation
import Observation
import SwiftData

/// The SwiftData-backed stores, grouped so `AppDependencies.init` can
/// assign them in one line (see `AppDependencies.stores`'s doc comment).
private struct Stores {
    let history: HistoryStore
    let dictionary: DictionaryStore
    let snippets: SnippetStore
    let appCategories: AppCategoryStore
    let appOverrides: AppOverrideStore
    let transforms: TransformStore
    let vocabulary: VocabularyStore
}

/// Composition root: every service is constructed once here and handed to views
/// via the SwiftUI environment. Tests build their own instances instead of
/// reaching for globals.
@MainActor @Observable final class AppDependencies {
    /// App Intents cannot read the SwiftUI environment, so they use this
    /// shared graph. It is nil before app initialization and in tests;
    /// intents handle that case without constructing another graph.
    private(set) static var shared: AppDependencies?

    let appState = AppState()
    let settings = SettingsStore()
    @ObservationIgnored lazy var onboardingPointerRetry = OnboardingPointerRetry(
        appState: appState,
        isPending: { [settings] in settings.onboardingPointerPending },
        present: { [settings] in
            OnboardingPointer.presentPending(settings: settings, shortcut: OnboardingPointer.shortcut(settings: settings))
        }
    )
    let shortcutConflicts = ShortcutConflictMonitor()
    let permissions: PermissionsService
    let launchAtLogin = LaunchAtLoginService()
    let audioCapture: AudioCaptureService
    let hotkeys: HotkeyService
    let modelManager: ModelManager
    /// The auxiliary CTC model's own download/load lifecycle,
    /// separate from `modelManager` since it isn't a selectable
    /// transcription engine. Shared between `dictation` and the Vocabulary
    /// settings tab so both see the same download state.
    let vocabularyBoosting = VocabularyBoostingModel()
    /// The voice-lock feature's diarizer model download/load
    /// lifecycle and the enrolled speaker's embedding, same "shared between
    /// `dictation` and its Settings tab" reasoning as `vocabularyBoosting`.
    let voiceLockModel = VoiceLockModel()
    let voiceEnrollment: VoiceEnrollmentStore
    /// Cross-language dictation's runtime translator, headless (no
    /// download/prepare lifecycle to track here; see `CrossLanguagePreparationRow`
    /// for the one place that needs SwiftUI to trigger a first-time
    /// language-pack download).
    let dictationTranslator = DictationTranslator()
    let modelContainer: ModelContainer
    /// The Library's stats; owned here so they survive switching panes.
    @ObservationIgnored lazy var insights = InsightsStore(container: modelContainer)
    /// The data stores, exposed as plain pass-through properties below so
    /// call sites read `dependencies.history`.
    private let stores: Stores
    var history: HistoryStore {
        stores.history
    }

    var dictionary: DictionaryStore {
        stores.dictionary
    }

    var snippets: SnippetStore {
        stores.snippets
    }

    var appCategories: AppCategoryStore {
        stores.appCategories
    }

    var appOverrides: AppOverrideStore {
        stores.appOverrides
    }

    var transforms: TransformStore {
        stores.transforms
    }

    var vocabulary: VocabularyStore {
        stores.vocabulary
    }

    let foundationModelsPolisher = FoundationModelsPolisher()
    let commandSession = CommandModelSession()
    let dictation: DictationCoordinator
    let commandMode: CommandModeCoordinator
    let fileTranscription: FileTranscriptionCoordinator
    @ObservationIgnored private(set) lazy var meetingNotes: MeetingNotesWindowController = MeetingNotesServices.makeWindow(
        appState: appState, models: modelManager, settings: settings, history: stores.history
    )
    let scratchpad: ScratchpadWindowController
    /// Plays kept recordings in the Library, one at a time.
    let recordingPlayer = RecordingPlayer()
    /// Library → "Transcribe Again With ▸".
    let retranscription: RetranscriptionService
    /// Where dictation aimed at EchoNode's own onboarding field is delivered.
    let inProcessTextSink = InProcessTextSink()
    /// Owns onboarding's engine pick and its (debounced) download start.
    let engineSelector: OnboardingEngineSelector

    /// Asks Settings → General to scroll to its Microphone section.
    let microphoneSectionRequest = SettingsScrollRequest()

    /// Which Settings pane is showing (persisted by `SettingsStore`); shared so
    /// menu bar and HUD actions like "History…" can select a pane.
    var selectedSettingsTab: SettingsTab {
        get { settings.selectedSettingsTab }
        set { settings.selectedSettingsTab = newValue }
    }

    /// - Parameters:
    ///   - permissions: where the permission states come from; live TCC by default.
    ///   - modelContainer: the SwiftData container; the on-disk store by default.
    ///   - voiceEnrollment: where the enrolled voice is stored; the app-support file by default.
    ///   - recordings: where "Keep recordings" stores audio; the app-support folder by default.
    ///   - startsServices: whether launch recovery, the shortcut listeners and
    ///     the model preparation run. Off only for the screenshot run, which
    ///     must touch no real state, audio or permissions; it then does not
    ///     publish `shared` either.
    init(
        permissions: PermissionsService = PermissionsService(),
        modelContainer: ModelContainer = AppDependencies.makeModelContainer(),
        voiceEnrollment: VoiceEnrollmentStore = VoiceEnrollmentStore(),
        recordings: RecordingFiles = RecordingFiles(directory: RecordingFiles.defaultDirectory),
        startsServices: Bool = true
    ) {
        self.permissions = permissions
        self.voiceEnrollment = voiceEnrollment
        audioCapture = AudioCaptureService(settings: settings)
        hotkeys = HotkeyService(settings: settings)
        // Shared with DictationCoordinator below — one instance each, so
        // ModelManager's prepare/download/status/removeDownload machinery
        // and the coordinator's live-session calls stay in sync.
        // One `.appleSpeech` engine, two instances by role — a batch
        // `AppleSpeechTranscriptionEngine` in ModelManager (file
        // transcription) and a streaming `AppleSpeechStreamingTranscription
        // Engine` in the controller (live dictation). Both back the same
        // OS `DictationTranscriber`; the split is which feeding mode each
        // dictation path needs, not two separate engines to the user.
        let nemotronStreaming = NemotronStreamingEngine()
        let appleSpeechStreaming = AppleSpeechStreamingTranscriptionEngine()
        let appState = appState
        let modelManager = Self.makeModelManager(
            settings: settings, appState: appState, vocabularyBoosting: vocabularyBoosting, nemotronStreaming: nemotronStreaming
        )
        self.modelManager = modelManager
        engineSelector = Self.makeEngineSelector(settings: settings, modelManager: modelManager, downloads: startsServices)
        let streamingController = StreamingDictationController(
            engines: [.nemotronStreaming: nemotronStreaming, .appleSpeech: appleSpeechStreaming],
            appState: appState,
            prepare: { [modelManager] kind in await modelManager.prepare(kind) }
        )
        self.modelContainer = modelContainer
        stores = Self.makeStores(context: modelContainer.mainContext, settings: settings, recordings: recordings)

        // Shared by both coordinators — one VAD model instance, one HUD
        // window, one insertion mechanism, matching AppState's shared phase
        // machine that keeps dictation and Command Mode mutually exclusive.
        let vad = SileroVoiceActivityDetector()
        let hud = HUDPanelController(appState: appState, audio: audioCapture, settings: settings)
        let insertion = InsertionService(inProcessSink: inProcessTextSink)
        let offers = Self.makeAfterInsertion(appState: appState, settings: settings, stores: stores, hud: hud)
        let soundFeedback = SoundFeedback(settings: settings)
        let systemAudioMuter = SystemAudioMuter(settings: settings)
        let enhancer = Self.makeEnhancer(
            stores: stores, settings: settings, polisher: foundationModelsPolisher, translator: dictationTranslator
        )

        let transcriber = DictationOutcomeBuilder(
            settings: settings, vad: vad, modelManager: modelManager, appOverrides: stores.appOverrides,
            enhancer: enhancer, streamingController: streamingController,
            vocabulary: stores.vocabulary, vocabularyBoosting: vocabularyBoosting
        )
        dictation = DictationCoordinator(
            appState: appState, settings: settings, permissions: permissions, hotkeys: hotkeys,
            audio: audioCapture, hud: hud, modelManager: modelManager, insertion: insertion,
            history: stores.history, appOverrides: stores.appOverrides, transcriber: transcriber,
            soundFeedback: soundFeedback, systemAudioMuter: systemAudioMuter, streamingController: streamingController,
            voiceLockModel: voiceLockModel, voiceEnrollment: voiceEnrollment, cleanupUndo: offers.undo,
            correctionLearner: offers.learner, languageSuggestion: offers.suggestion
        )
        commandMode = CommandModeCoordinator(
            appState: appState, settings: settings, permissions: permissions, audio: audioCapture,
            hud: hud, vad: vad, modelManager: modelManager, insertion: insertion,
            history: stores.history, dictionary: stores.dictionary, appOverrides: stores.appOverrides,
            commandSession: commandSession, soundFeedback: soundFeedback, systemAudioMuter: systemAudioMuter,
            transformRunner: TransformRunner(insertion: insertion, history: stores.history)
        )
        fileTranscription = FileTranscriptionCoordinator(
            appState: appState, settings: settings, modelManager: modelManager, history: stores.history,
            vocabulary: stores.vocabulary, vocabularyBoosting: vocabularyBoosting
        )
        scratchpad = ScratchpadWindowController(settings: settings)
        retranscription = RetranscriptionService(
            appState: appState, modelManager: modelManager, transcriber: transcriber, history: stores.history
        )
        wireHUDMenu(hud)

        if startsServices {
            startServices()
        }
    }

    private func startServices() {
        activateAndKickOffLaunchTasks()
        if settings.hasCompletedOnboarding, settings.onboardingPointerPending {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.onboardingPointerRetry.attempt()
            }
        }
    }

    /// The HUD is a bare panel outside any scene, so its Settings/History menu
    /// items ask the menu bar icon (inside the scene) to open Settings.
    private func wireHUDMenu(_ hud: HUDPanelController) {
        hud.onOpenSettings = { NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil) }
        hud.onOpenMicrophoneSettings = { [weak self] in
            self?.selectedSettingsTab = .general
            self?.microphoneSectionRequest.request()
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
        }
        hud.onOpenSystemMicrophoneSettings = { [weak self] in self?.permissions.openMicrophoneSettings() }
        hud.onCopyLastDictation = { [weak self] in
            guard let text = self?.stores.history.latestText() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        hud.onOpenHistory = { [weak self] in
            self?.selectedSettingsTab = .library
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
        }
    }

    /// Everything here runs once, at the very end of app construction.
    private func activateAndKickOffLaunchTasks() {
        // Crash recovery must claim (synchronously) before hotkey
        // monitoring activates below — otherwise a hotkey pressed moments
        // after launch could start a fresh recording (and its own
        // `beginSpool()`) before this ever gets to read the very file it's
        // trying to recover. See `RecordingRecovery.claimOrphanedRecording`'s
        // doc comment.
        let recoveredSamples = RecordingRecovery().claimOrphanedRecording()

        // Kept recordings expire after 7 days: sweep now, then every few hours
        // for a session that stays open longer.
        let history = history
        Task {
            while !Task.isCancelled {
                await history.reconcileRecordings()
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }

        // The app has exactly one composition root, created at launch — this
        // is where both hotkey-driven loops (and the scratchpad toggle) come alive.
        dictation.activate()
        commandMode.activate()
        scratchpad.activate()

        // Download the selected engine's model proactively at launch rather
        // than waiting for the first dictation to trigger it lazily — a
        // fresh install's very first Fn press otherwise blocks on a
        // multi-minute download with no warning it's coming. Recovery
        // transcription (if any) is sequenced *after* this in the same Task,
        // not fired concurrently.
        Task {
            await modelManager.prepare(settings.transcriptionEngine)
            // With vocabulary boosting enabled, the CTC model must reload
            // every launch too: rescoring silently no-ops when the model
            // isn't loaded.
            if settings.vocabularyBoostingEnabled {
                await vocabularyBoosting.prepare()
            }
            // Same reload-on-relaunch reasoning as vocabulary boosting
            // above, for the voice-lock diarizer models.
            if settings.voiceLockEnabled {
                await voiceLockModel.prepare()
            }
            if let recoveredSamples {
                await dictation.recoverPendingRecording(recoveredSamples)
            }
        }

        Self.shared = self
    }

    private static func makeModelManager(
        settings: SettingsStore, appState: AppState, vocabularyBoosting: VocabularyBoostingModel,
        nemotronStreaming: NemotronStreamingEngine
    ) -> ModelManager {
        let modelManager = ModelManager(
            settings: settings,
            parakeet: ParakeetTranscriptionEngine(), parakeetUltra: ParakeetTranscriptionEngine(model: .ultra),
            whisper: WhisperKitTranscriptionEngine(),
            nemotronStreaming: nemotronStreaming,
            appleSpeech: AppleSpeechTranscriptionEngine(),
            isIdle: { appState.phase == .idle }
        )
        modelManager.onEngineUnloaded = { _ in vocabularyBoosting.invalidateRescorerCache() }
        modelManager.startMonitoring()
        return modelManager
    }

    /// What watches the field after a dictation was inserted: the "Undo
    /// cleanup" offer, and "Learn words from my corrections", which is gated on
    /// its setting and on the per-app and per-site "dictation off" rules. An
    /// undo ends the learner's session.
    private struct AfterInsertion {
        let undo: CleanupUndoOffer
        let learner: CorrectionLearner
        let suggestion: LanguageSuggestionOffer
    }

    private static func makeAfterInsertion(
        appState: AppState, settings: SettingsStore, stores: Stores, hud: HUDPanelController
    ) -> AfterInsertion {
        let undo = CleanupUndoOffer(
            appState: appState, undoer: CleanupUndoer(), history: stores.history, shortcut: UndoKeyboardShortcut(),
            present: { hud.showUndoOffer() }, dismissPill: { hud.hide() }, flash: { hud.flash($0) }
        )
        let offer = LanguageSuggestionOffer(
            appState: appState, settings: settings,
            present: { hud.showLanguageSuggestion() }, dismissPill: { hud.hide() }, flash: { hud.flash($0) }
        )
        hud.onTakeover = { [weak undo, weak offer] in
            undo?.withdraw()
            offer?.withdraw()
        }
        let learner = CorrectionLearner(
            appState: appState,
            vocabulary: stores.vocabulary,
            isEnabled: { settings.learnWordsFromCorrections },
            isDisabled: { stores.appOverrides.isDisabled(bundleID: $0, url: $1) }
        )
        undo.onRestored = { [weak learner] in learner?.stop() }
        return AfterInsertion(undo: undo, learner: learner, suggestion: offer)
    }

    /// Without services (the screenshot run) the engine step must not start a download.
    private static func makeEngineSelector(
        settings: SettingsStore, modelManager: ModelManager, downloads: Bool
    ) -> OnboardingEngineSelector {
        OnboardingEngineSelector(settings: settings) { kind in
            if downloads {
                await modelManager.prepare(kind)
            }
        }
    }

    private static func makeEnhancer(
        stores: Stores, settings: SettingsStore, polisher: FoundationModelsPolisher, translator: DictationTranslator
    ) -> DictationEnhancer {
        DictationEnhancer(
            dictionary: stores.dictionary,
            snippets: stores.snippets,
            appCategories: stores.appCategories,
            settings: settings,
            polisher: polisher,
            translator: translator
        )
    }

    private static func makeStores(context: ModelContext, settings: SettingsStore, recordings: RecordingFiles) -> Stores {
        Stores(
            history: HistoryStore(context: context, recordings: recordings, keepsRecordings: { settings.keepRecordings }),
            dictionary: DictionaryStore(context: context),
            snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context),
            appOverrides: AppOverrideStore(context: context),
            transforms: TransformStore(context: context),
            vocabulary: VocabularyStore(context: context)
        )
    }

    private static let persistentModels: [any PersistentModel.Type] = [
        DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
        AppOverride.self, URLOverride.self, TransformPreset.self, VocabularyTerm.self
    ]

    /// The on-disk container, or an in-memory one when asked for or when the
    /// store cannot be opened.
    static func makeModelContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema(persistentModels)
        if !inMemory {
            do {
                return try ModelContainer(for: schema)
            } catch {
                // A corrupt or inaccessible on-disk store must never keep
                // dictation itself from working; fall back to in-memory (nothing
                // persists across launches) rather than crashing at launch.
                Log.app.error("Falling back to an in-memory data store: \(error.localizedDescription, privacy: .public)")
            }
        }
        // An in-memory container for these simple models cannot realistically fail.
        // swiftlint:disable:next force_try
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
}
