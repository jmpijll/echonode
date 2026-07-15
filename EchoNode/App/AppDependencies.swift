import Observation
import SwiftData

/// Composition root: every service is constructed once here and handed to views
/// via the SwiftUI environment. Tests build their own instances instead of
/// reaching for globals.
@MainActor @Observable final class AppDependencies {
    let appState = AppState()
    let settings = SettingsStore()
    let permissions = PermissionsService()
    let launchAtLogin = LaunchAtLoginService()
    let audioCapture = AudioCaptureService()
    let hotkeys: HotkeyService
    let modelManager: ModelManager
    let modelContainer: ModelContainer
    let history: HistoryStore
    let dictionary: DictionaryStore
    let snippets: SnippetStore
    let appCategories: AppCategoryStore
    let appOverrides: AppOverrideStore
    let foundationModelsPolisher = FoundationModelsPolisher()
    let commandSession = CommandModelSession()
    let dictation: DictationCoordinator
    let commandMode: CommandModeCoordinator
    let scratchpad: ScratchpadWindowController

    /// Which Settings tab is showing; not persisted — just shared UI state
    /// so menu bar actions like "Open History" can select a tab.
    var selectedSettingsTab: SettingsTab = .general

    init() {
        hotkeys = HotkeyService(settings: settings)
        modelManager = ModelManager(
            settings: settings,
            parakeet: ParakeetTranscriptionEngine(),
            whisper: WhisperKitTranscriptionEngine()
        )
        modelContainer = Self.makeModelContainer()
        history = HistoryStore(context: modelContainer.mainContext)
        dictionary = DictionaryStore(context: modelContainer.mainContext)
        snippets = SnippetStore(context: modelContainer.mainContext)
        appCategories = AppCategoryStore(context: modelContainer.mainContext)
        appOverrides = AppOverrideStore(context: modelContainer.mainContext)

        // Shared by both coordinators — one VAD model instance, one HUD
        // window, one insertion mechanism, matching AppState's shared phase
        // machine that keeps dictation and Command Mode mutually exclusive.
        let vad = SileroVoiceActivityDetector()
        let hud = HUDPanelController(appState: appState, audio: audioCapture, settings: settings)
        let insertion = InsertionService()
        let soundFeedback = SoundFeedback(settings: settings)
        let systemAudioMuter = SystemAudioMuter(settings: settings)

        dictation = DictationCoordinator(
            appState: appState,
            settings: settings,
            permissions: permissions,
            hotkeys: hotkeys,
            audio: audioCapture,
            hud: hud,
            vad: vad,
            modelManager: modelManager,
            insertion: insertion,
            history: history,
            dictionary: dictionary,
            snippets: snippets,
            appCategories: appCategories,
            appOverrides: appOverrides,
            polisher: foundationModelsPolisher,
            soundFeedback: soundFeedback,
            systemAudioMuter: systemAudioMuter
        )
        commandMode = CommandModeCoordinator(
            appState: appState,
            settings: settings,
            permissions: permissions,
            audio: audioCapture,
            hud: hud,
            vad: vad,
            modelManager: modelManager,
            insertion: insertion,
            history: history,
            dictionary: dictionary,
            appOverrides: appOverrides,
            commandSession: commandSession,
            soundFeedback: soundFeedback,
            systemAudioMuter: systemAudioMuter
        )
        scratchpad = ScratchpadWindowController(settings: settings)
        // The app has exactly one composition root, created at launch — this
        // is where both hotkey-driven loops (and the scratchpad toggle) come alive.
        dictation.activate()
        commandMode.activate()
        scratchpad.activate()

        // Download the selected engine's model proactively at launch rather
        // than waiting for the first dictation to trigger it lazily — a
        // fresh install's very first Fn press otherwise blocks on a
        // multi-minute download with no warning it's coming.
        Task { await modelManager.prepare(settings.transcriptionEngine) }
    }

    private static func makeModelContainer() -> ModelContainer {
        do {
            return try ModelContainer(
                for: DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
                AppOverride.self
            )
        } catch {
            // A corrupt or inaccessible on-disk store must never keep
            // dictation itself from working; fall back to in-memory (nothing
            // persists across launches) rather than crashing at launch.
            Log.app.error("Falling back to an in-memory data store: \(error.localizedDescription, privacy: .public)")
            // An in-memory container for these simple models cannot realistically fail.
            let inMemory = ModelConfiguration(isStoredInMemoryOnly: true)
            // swiftlint:disable:next force_try
            return try! ModelContainer(
                for: DictationHistoryEntry.self, DictionaryEntry.self, VoiceSnippet.self, AppCategoryAssignment.self,
                AppOverride.self,
                configurations: inMemory
            )
        }
    }
}
