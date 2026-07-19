import AppIntents

/// M30 — starts dictation from outside the app (Shortcuts, `shortcuts run`,
/// an Automation, another script), the scriptable answer to VoiceInk's open
/// "CLI command, agent-callable" request and Superwhisper's deep links.
///
/// `supportedModes: .background` (macOS 26) is the load-bearing choice
/// here, verified against the real SDK before writing this: without it, an
/// App Intent's default behavior brings the owning app to the foreground
/// when it runs, which would steal focus away from whatever app the user
/// is about to dictate into — silently reopening the exact insertion-target
/// problem M27 just fixed, from a different angle. `.background` runs
/// `perform()` without activating EchoNode at all, so the frontmost app
/// (and therefore `DictationCoordinator`'s own frontmost-app read at
/// record-end) stays whatever the user was actually using.
struct StartDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Dictation"
    static let description = IntentDescription(
        "Starts EchoNode dictation without switching away from your current app."
    )
    static var supportedModes: IntentModes {
        .background
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let dependencies = AppDependencies.shared else {
            throw EchoNodeIntentError.appNotReady
        }
        dependencies.dictation.startDictation()
        return .result()
    }
}
