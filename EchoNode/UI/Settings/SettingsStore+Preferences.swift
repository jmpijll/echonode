import Foundation

extension SettingsStore {
    /// Which behavior a given hotkey source should use.
    func hotkeyMode(for source: HotkeySource) -> HotkeyMode {
        switch source {
        case .fnKey: fnKeyMode
        case .keyboardShortcut: keyboardShortcutMode
        case .mouseButton: mouseButtonMode
        }
    }
}
