import KeyboardShortcuts

/// The recorded keyboard shortcuts EchoNode registers globally.
nonisolated enum ShortcutPurpose: CaseIterable, Hashable {
    case dictation
    case commandMode
    case scratchpad
    case undoCleanup
}

/// Finds recorded shortcuts that share one key combination. Two global
/// hotkeys on the same combination fire together (or one never fires), and
/// the recorder itself only knows about system and menu conflicts, not about
/// EchoNode's own other shortcuts.
nonisolated enum HotkeyConflictDetector {
    /// The other purposes bound to the same combination as `purpose`, in
    /// `ShortcutPurpose.allCases` order. Empty when `purpose` is unbound or
    /// its combination is unique.
    static func conflicts(
        for purpose: ShortcutPurpose, in assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut]
    ) -> [ShortcutPurpose] {
        guard let shortcut = assignments[purpose] else { return [] }
        return ShortcutPurpose.allCases.filter { $0 != purpose && assignments[$0] == shortcut }
    }
}

/// Which input a dictation hotkey comes from; the persisted raw value is the
/// user's choice of primary shortcut.
extension HotkeySource {
    /// Picks the primary shortcut for a user who has never chosen one: the
    /// first source already in use, so an existing setup keeps its shortcut
    /// front and center, and Fn for everyone else.
    static func initialPrimary(fnEnabled: Bool, customShortcutSet: Bool, mouseButtonEnabled: Bool) -> HotkeySource {
        if fnEnabled {
            return .fnKey
        }
        if customShortcutSet {
            return .keyboardShortcut
        }
        if mouseButtonEnabled {
            return .mouseButton
        }
        return .fnKey
    }
}
