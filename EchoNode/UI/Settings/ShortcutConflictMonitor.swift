import KeyboardShortcuts
import Observation

/// Live view of which of EchoNode's recorded shortcuts collide. Each
/// recorder calls `refresh()` from its `onChange`, so a warning appears the
/// moment a combination is recorded and disappears when it is changed again.
@MainActor @Observable final class ShortcutConflictMonitor {
    private static let names: [ShortcutPurpose: KeyboardShortcuts.Name] = [
        .dictation: .dictation, .commandMode: .commandMode, .scratchpad: .scratchpad,
        .undoCleanup: .undoCleanup
    ]

    private(set) var assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [:]
    private let reader: @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut?

    init(
        reader: @escaping @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = {
            KeyboardShortcuts.getShortcut(for: $0)
        }
    ) {
        self.reader = reader
        refresh()
    }

    func refresh() {
        assignments = Self.names.reduce(into: [:]) { result, entry in
            result[entry.key] = reader(entry.value)
        }
    }

    func conflicts(for purpose: ShortcutPurpose) -> [ShortcutPurpose] {
        HotkeyConflictDetector.conflicts(for: purpose, in: assignments)
    }
}
