/// Which physical input produced a `HotkeyEdge` — the Fn key, the
/// user-configurable custom shortcut, or a spare mouse button (M15).
///
/// Exists so `HotkeyMode` can be set independently per source (M32,
/// `SettingsStore.hotkeyMode(for:)`) and so `HotkeyPressTracker` can track
/// hold duration per source without one source's held key affecting another.
nonisolated enum HotkeySource: String, Hashable, CaseIterable {
    case fnKey
    case keyboardShortcut
    case mouseButton
}
