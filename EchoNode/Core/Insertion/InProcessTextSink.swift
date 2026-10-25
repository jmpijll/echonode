import AppKit

/// Where a dictation that started in one of EchoNode's own windows goes,
/// decided once when recording starts (`InsertionService.ownAppDestination`).
enum OwnAppDestination {
    /// The onboarding Try-it field that was accepting then — and only that
    /// registration of it.
    case sink(InProcessTextSink.Target)
    /// Any other EchoNode window: nothing is typed, the transcript stays in
    /// History.
    case refused
}

/// A text field inside EchoNode's own onboarding window that wants dictated
/// text delivered directly, in-process. Used by the "Try it" step.
///
/// Accessibility or the clipboard would route a request for a field in our own
/// process through our own main run loop, which can stall until the AX
/// messaging timeout. A dictation that starts while the field is accepting
/// (registered, focused, in the key window) gets a `Target` for that exact
/// registration; delivery goes to it or fails, and never follows the key
/// window around.
@MainActor final class InProcessTextSink {
    /// Identifies one registration; a stale one (the view was dismissed, or
    /// registered again) no longer delivers.
    final class Target {}

    private var receiver: ((String) -> Void)?
    private var target: Target?
    private weak var window: NSWindow?
    private var fieldFocused = false
    private let keyWindow: () -> NSWindow?

    init(keyWindow: @escaping () -> NSWindow? = { NSApp.keyWindow }) {
        self.keyWindow = keyWindow
    }

    var isRegistered: Bool {
        receiver != nil
    }

    func register(_ receiver: @escaping (String) -> Void) {
        self.receiver = receiver
        target = Target()
    }

    func attach(window: NSWindow?) {
        self.window = window
    }

    func setFieldFocused(_ focused: Bool) {
        fieldFocused = focused
    }

    func unregister() {
        receiver = nil
        target = nil
        window = nil
        fieldFocused = false
    }

    /// The destination for a dictation that is starting now: non-nil only
    /// while the field is focused in the key window.
    func captureTarget() -> Target? {
        guard let target, fieldFocused, let window, keyWindow() === window else { return nil }
        return target
    }

    /// Hands `text` to the field `target` was captured for; `false` when that
    /// registration is gone.
    func deliver(_ text: String, to target: Target) -> Bool {
        guard target === self.target, let receiver else { return false }
        receiver(text)
        return true
    }
}
