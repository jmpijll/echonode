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

    func tone(for category: AppCategory) -> ToneStyle {
        if let saved = toneByCategory[category.rawValue].flatMap(ToneStyle.init) {
            return saved
        }
        // Code defaults to Literal, not Casual — every other tone
        // implies rewording, which corrupts dictated identifiers.
        return category == .code ? .literal : .casual
    }

    func setTone(_ tone: ToneStyle, for category: AppCategory) {
        toneByCategory[category.rawValue] = tone.rawValue
    }
}
