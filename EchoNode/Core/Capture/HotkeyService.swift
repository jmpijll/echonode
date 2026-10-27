import KeyboardShortcuts
import Observation

extension KeyboardShortcuts.Name {
    /// The user-configurable dictation shortcut, complementing the built-in Fn key.
    /// KeyboardShortcuts persists the recorded combo itself under this name.
    static let dictation = Self("dictation")
    /// Command Mode's dedicated shortcut — deliberately separate
    /// from `.dictation` and never bound to Fn.
    static let commandMode = Self("commandMode")
    /// Toggles the floating scratchpad window; Option+S by default,
    /// unlike `.dictation`/`.commandMode` which start unbound.
    static let scratchpad = Self("scratchpad", initial: .init(.s, modifiers: [.option]))
    /// Takes back the last cleanup; unbound until the user records one, and
    /// only live while "Undo cleanup" is on offer (`UndoKeyboardShortcut`).
    static let undoCleanup = Self("undoCleanup")
}

/// Funnels every dictation hotkey source into one stream of `HotkeyEdge`s,
/// tagged with the `HotkeySource` that produced it.
///
/// Sources: the Fn key (event tap, needs Accessibility), the KeyboardShortcuts
/// combo (no special permission), and a spare mouse button. Hold/toggle/
/// hybrid semantics are applied later by `HotkeyIntentMapper`, per source —
/// this service only reports tagged edges.
@MainActor @Observable final class HotkeyService {
    /// Receives edges from all sources; set once by the dictation coordinator.
    @ObservationIgnored var onEdge: ((HotkeySource, HotkeyEdge) -> Void)?

    /// Whether the Fn event tap is currently installed — false when the user
    /// disabled the Fn key or Accessibility trust is missing.
    private(set) var isFnMonitorActive = false
    /// Whether the mouse button event tap is currently installed —
    /// false when the user disabled it or Accessibility trust is missing.
    private(set) var isMouseButtonMonitorActive = false

    private let fnMonitor = FnKeyMonitor()
    private let mouseMonitor = MouseButtonMonitor()
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// Installs the shortcut listeners. Call once at app start, then
    /// `refreshFnMonitor`/`refreshMouseButtonMonitor` whenever settings or
    /// permissions change.
    func activate(accessibilityGranted: Bool) {
        fnMonitor.onEdge = { [weak self] edge in self?.onEdge?(.fnKey, edge) }
        mouseMonitor.onEdge = { [weak self] edge in self?.onEdge?(.mouseButton, edge) }
        KeyboardShortcuts.onKeyDown(for: .dictation) { [weak self] in self?.onEdge?(.keyboardShortcut, .down) }
        KeyboardShortcuts.onKeyUp(for: .dictation) { [weak self] in self?.onEdge?(.keyboardShortcut, .up) }
        refreshFnMonitor(accessibilityGranted: accessibilityGranted)
        refreshMouseButtonMonitor(accessibilityGranted: accessibilityGranted)
    }

    /// Starts or stops the Fn event tap to match the setting and permission state.
    func refreshFnMonitor(accessibilityGranted: Bool) {
        if settings.fnKeyEnabled, accessibilityGranted {
            isFnMonitorActive = fnMonitor.start()
        } else {
            fnMonitor.stop()
            isFnMonitorActive = false
        }
    }

    /// Starts or stops the mouse button event tap to match the setting and
    /// permission state, and keeps the watched button number current.
    func refreshMouseButtonMonitor(accessibilityGranted: Bool) {
        mouseMonitor.buttonNumber = settings.mouseButtonNumber
        if settings.mouseButtonEnabled, accessibilityGranted {
            isMouseButtonMonitorActive = mouseMonitor.start()
        } else {
            mouseMonitor.stop()
            isMouseButtonMonitorActive = false
        }
    }
}
