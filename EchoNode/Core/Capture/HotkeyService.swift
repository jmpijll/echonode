import KeyboardShortcuts
import Observation

extension KeyboardShortcuts.Name {
    /// The user-configurable dictation shortcut, complementing the built-in Fn key.
    /// KeyboardShortcuts persists the recorded combo itself under this name.
    static let dictation = Self("dictation")
    /// Command Mode's dedicated shortcut (ADR 0006) — deliberately separate
    /// from `.dictation` and never bound to Fn.
    static let commandMode = Self("commandMode")
    /// Toggles the floating scratchpad window (M8); Option+S by default,
    /// unlike `.dictation`/`.commandMode` which start unbound.
    static let scratchpad = Self("scratchpad", initial: .init(.s, modifiers: [.option]))
}

/// Funnels every dictation hotkey source into one stream of `HotkeyEdge`s.
///
/// Sources: the Fn key (event tap, needs Accessibility) and the
/// KeyboardShortcuts combo (no special permission). Hold/toggle semantics are
/// applied later by `HotkeyIntentMapper` — this service only reports edges.
@MainActor @Observable final class HotkeyService {
    /// Receives edges from all sources; set once by the dictation coordinator.
    @ObservationIgnored var onEdge: ((HotkeyEdge) -> Void)?

    /// Whether the Fn event tap is currently installed — false when the user
    /// disabled the Fn key or Accessibility trust is missing.
    private(set) var isFnMonitorActive = false

    private let fnMonitor = FnKeyMonitor()
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// Installs the shortcut listeners. Call once at app start, then
    /// `refreshFnMonitor` whenever settings or permissions change.
    func activate(accessibilityGranted: Bool) {
        fnMonitor.onEdge = { [weak self] edge in self?.onEdge?(edge) }
        KeyboardShortcuts.onKeyDown(for: .dictation) { [weak self] in self?.onEdge?(.down) }
        KeyboardShortcuts.onKeyUp(for: .dictation) { [weak self] in self?.onEdge?(.up) }
        refreshFnMonitor(accessibilityGranted: accessibilityGranted)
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
}
