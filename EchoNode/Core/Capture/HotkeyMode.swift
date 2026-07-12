/// How the dictation hotkey behaves.
nonisolated enum HotkeyMode: String, CaseIterable {
    /// Recording runs while the key is held; releasing it stops.
    case pushToTalk
    /// One press starts recording, the next press stops.
    case toggle

    /// User-visible name for the Dictation settings picker.
    var displayName: String {
        switch self {
        case .pushToTalk: String(localized: "Hold to talk")
        case .toggle: String(localized: "Toggle")
        }
    }
}
