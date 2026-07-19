/// How a dictation hotkey source behaves. Independent per source since M32
/// (`SettingsStore.hotkeyMode(for:)`) — previously one setting applied to
/// every source (Fn key, custom shortcut, mouse button) alike.
nonisolated enum HotkeyMode: String, CaseIterable {
    /// Recording runs while the key is held; releasing it stops.
    case pushToTalk
    /// One press starts recording, the next press stops.
    case toggle
    /// A quick tap behaves like `toggle`; holding past
    /// `HotkeyIntentMapper.hybridHoldThreshold` behaves like `pushToTalk`.
    /// Matches VoiceInk's own shipped "Hybrid" mode (PR #579).
    case hybrid

    /// User-visible name for the Dictation settings picker.
    var displayName: String {
        switch self {
        case .pushToTalk: String(localized: "Hold to talk")
        case .toggle: String(localized: "Toggle")
        case .hybrid: String(localized: "Hybrid")
        }
    }

    /// One-line explanation shown under the picker for whichever source it
    /// governs (Fn key, custom shortcut, or mouse button).
    var explanation: String {
        switch self {
        case .pushToTalk:
            String(localized: "Recording runs while the key is held down and stops when you release it.")
        case .toggle:
            String(localized: "Press once to start recording, press again to stop.")
        case .hybrid:
            String(
                localized: """
                A quick tap toggles recording on and off, like Toggle. Hold the key down instead and it stops \
                the moment you release, like Hold to talk.
                """
            )
        }
    }
}
