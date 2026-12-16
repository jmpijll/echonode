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
    let settings: SettingsStore
    @ObservationIgnored lazy var onboardingPointerRetry = OnboardingPointerRetry(
        appState: appState,
        isPending: { [settings] in settings.onboardingPointerPending },
        present: { [settings] in
            OnboardingPointer.presentPending(settings: settings, shortcut: OnboardingPointer.shortcut(settings: settings))
        }
    )
    let shortcutConflicts: ShortcutConflictMonitor
    let permissions: PermissionsService
    let launchAtLogin = LaunchAtLoginService()
    /// The app's one Sparkle updater; created here, started only by `startServices()`.
    let updates: UpdateService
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
    /// `true` when the on-disk SwiftData store could not be opened and EchoNode
    /// fell back to an in-memory store (nothing persists across quits).
    let isUsingVolatileStorage: Bool
    /// Explicit owner for the launch preparation/recovery task and periodic
    /// recording reconciliation loop.
    @ObservationIgnored let lifecycleTasks: AppLifecycleTasks
    /// Removed in `deinit`, so short-lived test instances don't leak observers.
    @ObservationIgnored var terminationObserver: (any NSObjectProtocol)?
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
    let dictationPrewarmer: DictationPrewarmer
    let commandPrewarmer: DictationPrewarmer
    let vad = SileroVoiceActivityDetector()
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
    ///   - settings: user preferences store; standard defaults by default.
    ///   - permissions: where the permission states come from; live TCC by default.
    ///   - modelContainer: the SwiftData container; the on-disk store by default.
    ///   - isUsingVolatileStorage: overrides degraded-storage reporting (defaults
    ///     to `false` for injected containers and follows on-disk fallback otherwise).
    ///   - voiceEnrollment: where the enrolled voice is stored; the app-support file by default.
    ///   - recordings: where "Keep recordings" stores audio; the app-support folder by default.
    ///   - recordingRecovery: shared crash-recovery spool; app-support default.
    ///   - lifecycleTasks: explicit owner for launch and periodic background tasks.
    ///   - startsServices: whether launch recovery, listeners, monitoring and
    ///     model preparation run. Off for screenshot runs and tests; leaves
    ///     `shared` unset too.
    init(
        settings: SettingsStore = SettingsStore(),
        permissions: PermissionsService = PermissionsService(),
        modelContainer: ModelContainer? = nil,
        isUsingVolatileStorage: Bool? = nil,
        voiceEnrollment: VoiceEnrollmentStore = VoiceEnrollmentStore(),
        recordings: RecordingFiles = RecordingFiles(directory: RecordingFiles.defaultDirectory),
        recordingRecovery: RecordingRecovery = RecordingRecovery(),
        lifecycleTasks: AppLifecycleTasks = AppLifecycleTasks(),
        startsServices: Bool = true
    ) {
        self.settings = settings
        shortcutConflicts = startsServices ? ShortcutConflictMonitor() : ShortcutConflictMonitor(reader: { _ in nil })
        self.permissions = permissions
        self.voiceEnrollment = voiceEnrollment
        self.lifecycleTasks = lifecycleTasks
        updates = UpdateService(appState: appState, settings: settings)
        audioCapture = AudioCaptureService(settings: settings, recovery: recordingRecovery)
        hotkeys = HotkeyService(settings: settings)
        let speech = Self.makeSpeechStack(settings: settings, appState: appState, vocabularyBoosting: vocabularyBoosting)
        modelManager = speech.modelManager
        engineSelector = Self.makeEngineSelector(settings: settings, modelManager: speech.modelManager, downloads: startsServices)
        let storage = Self.resolveStorage(modelContainer: modelContainer, isUsingVolatileStorage: isUsingVolatileStorage)
        self.modelContainer = storage.container
        self.isUsingVolatileStorage = storage.isVolatile
        stores = Self.makeStores(
            context: storage.container.mainContext, settings: settings, recordings: recordings, isPersistent: !storage.isVolatile
        )

        dictationPrewarmer = DictationPrewarmer(appState: appState, polisher: foundationModelsPolisher)
        commandPrewarmer = DictationPrewarmer(appState: appState, polisher: commandSession)
        let hud = HUDPanelController(appState: appState, audio: audioCapture, settings: settings)
        let insertion = InsertionService(inProcessSink: inProcessTextSink)
        let offers = Self.makeAfterInsertion(appState: appState, settings: settings, stores: stores, hud: hud, live: startsServices)
        let soundFeedback = SoundFeedback(settings: settings)
        let systemAudioMuter = SystemAudioMuter(settings: settings)
        let transcriber = DictationOutcomeBuilder(
            settings: settings, vad: vad, modelManager: speech.modelManager, appOverrides: stores.appOverrides,
            enhancer: Self.makeEnhancer(
                stores: stores, settings: settings, polisher: foundationModelsPolisher, translator: dictationTranslator
            ),
            streamingController: speech.streamingController, vocabulary: stores.vocabulary, vocabularyBoosting: vocabularyBoosting
        )
        dictation = DictationCoordinator(
            appState: appState, settings: settings, permissions: permissions, hotkeys: hotkeys, audio: audioCapture,
            hud: hud, modelManager: speech.modelManager, insertion: insertion, history: stores.history,
            appOverrides: stores.appOverrides, transcriber: transcriber, soundFeedback: soundFeedback,
            systemAudioMuter: systemAudioMuter, streamingController: speech.streamingController,
            voiceLockModel: voiceLockModel, voiceEnrollment: voiceEnrollment, cleanupUndo: offers.undo,
            correctionLearner: offers.learner, languageSuggestion: offers.suggestion, prewarmer: dictationPrewarmer
        )
        commandMode = CommandModeCoordinator(
            appState: appState, settings: settings, permissions: permissions, audio: audioCapture, hud: hud, vad: vad,
            modelManager: speech.modelManager, insertion: insertion, history: stores.history, dictionary: stores.dictionary,
            appOverrides: stores.appOverrides, commandSession: commandSession, soundFeedback: soundFeedback,
            systemAudioMuter: systemAudioMuter, transformRunner: TransformRunner(insertion: insertion, history: stores.history),
            prewarmer: commandPrewarmer
        )
        fileTranscription = FileTranscriptionCoordinator(
            appState: appState, settings: settings, modelManager: speech.modelManager, history: stores.history,
            vocabulary: stores.vocabulary, vocabularyBoosting: vocabularyBoosting
        )
        scratchpad = ScratchpadWindowController(settings: settings)
        retranscription = RetranscriptionService(
            appState: appState, modelManager: speech.modelManager, transcriber: transcriber, history: stores.history
        )
        wireHUDMenu(hud)

        if startsServices {
            startServices()
        }
    }

    isolated deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        lifecycleTasks.cancel()
    }

    static func setShared(_ dependencies: AppDependencies) {
        shared = dependencies
    }

    private struct SpeechStack {
        let modelManager: ModelManager
        let streamingController: StreamingDictationController
    }

    private static func makeSpeechStack(
        settings: SettingsStore, appState: AppState, vocabularyBoosting: VocabularyBoostingModel
    ) -> SpeechStack {
        let nemotronStreaming = NemotronStreamingEngine(vocabulary: { terms in await vocabularyBoosting.streamingVocabulary(terms) })
        let appleSpeechStreaming = AppleSpeechStreamingTranscriptionEngine()
        let modelManager = ModelManager(
            settings: settings,
            parakeet: ParakeetTranscriptionEngine(), parakeetUltra: ParakeetTranscriptionEngine(model: .ultra),
            whisper: WhisperKitTranscriptionEngine(),
            nemotronStreaming: nemotronStreaming,
            appleSpeech: AppleSpeechTranscriptionEngine(),
            isIdle: { appState.phase == .idle }
        )
        modelManager.onEngineUnloaded = { _ in vocabularyBoosting.invalidateRescorerCache() }
        let streamingController = StreamingDictationController(
            engines: [.nemotronStreaming: nemotronStreaming, .appleSpeech: appleSpeechStreaming],
            appState: appState, prepare: { [modelManager] kind in await modelManager.prepare(kind) }
        )
        return SpeechStack(modelManager: modelManager, streamingController: streamingController)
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
        appState: AppState, settings: SettingsStore, stores: Stores, hud: HUDPanelController, live: Bool
    ) -> AfterInsertion {
        let shortcut: any UndoShortcutArming = live ? UndoKeyboardShortcut() : NoOpUndoShortcut()
        let undo = CleanupUndoOffer(
            appState: appState, undoer: CleanupUndoer(), history: stores.history, shortcut: shortcut,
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

    private static func makeStores(
        context: ModelContext, settings: SettingsStore, recordings: RecordingFiles, isPersistent: Bool
    ) -> Stores {
        Stores(
            history: HistoryStore(
                context: context,
                recordings: isPersistent ? recordings : nil,
                isPersistent: isPersistent,
                keepsRecordings: { settings.keepRecordings }
            ),
            dictionary: DictionaryStore(context: context),
            snippets: SnippetStore(context: context),
            appCategories: AppCategoryStore(context: context),
            appOverrides: AppOverrideStore(context: context),
            transforms: TransformStore(context: context),
            vocabulary: VocabularyStore(context: context)
        )
    }
}
