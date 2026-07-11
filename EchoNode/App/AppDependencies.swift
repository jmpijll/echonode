import Observation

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
    let dictation: DictationCoordinator

    init() {
        hotkeys = HotkeyService(settings: settings)
        modelManager = ModelManager(
            settings: settings,
            parakeet: ParakeetTranscriptionEngine(),
            whisper: WhisperKitTranscriptionEngine()
        )
        dictation = DictationCoordinator(
            appState: appState,
            settings: settings,
            permissions: permissions,
            hotkeys: hotkeys,
            audio: audioCapture,
            hud: HUDPanelController(appState: appState, audio: audioCapture),
            vad: SileroVoiceActivityDetector(),
            modelManager: modelManager
        )
        // The app has exactly one composition root, created at launch — this
        // is where the dictation loop (hotkey listeners included) comes alive.
        dictation.activate()
    }
}
