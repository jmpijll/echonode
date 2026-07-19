import AppIntents

/// M30 — makes EchoNode's intents discoverable in Shortcuts, Spotlight, and
/// Siri. Declaring this conformance is enough for the app's own build
/// (already wired for App Intents metadata extraction, confirmed via a real
/// build) to pick these up — no separate runtime registration needed for
/// discovery, only `AppDependencies.shared` (see that type's doc comment)
/// for reaching the running app's state once an intent actually fires.
struct EchoNodeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: [
                "Start dictation in \(.applicationName)",
                "Start \(.applicationName)"
            ],
            shortTitle: "Start Dictation",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: StopDictationIntent(),
            phrases: [
                "Stop dictation in \(.applicationName)",
                "Stop \(.applicationName)"
            ],
            shortTitle: "Stop Dictation",
            systemImageName: "mic.slash.fill"
        )
        AppShortcut(
            intent: TranscribeAudioFileIntent(),
            phrases: ["Transcribe a file with \(.applicationName)"],
            shortTitle: "Transcribe Audio File",
            systemImageName: "waveform"
        )
    }
}
