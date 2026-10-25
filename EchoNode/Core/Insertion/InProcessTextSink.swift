import AppKit

/// A text field inside one of EchoNode's own windows that wants dictated text
/// delivered directly, in-process. Used by onboarding's "Try it" step.
///
/// Going through Accessibility or the clipboard for a field in our own
/// process makes the request round-trip through our own main run loop, which
/// can stall until the AX messaging timeout, and it relies on an
/// accessory-policy app actually being frontmost. So while a sink is
/// registered `FocusedAXElement` stops reading our own windows, and a
/// dictation that started in the field delivers to it directly.
///
/// The destination is decided once, when the dictation ends its recording
/// (`captureTarget`), like the AX element is: the sink hands out a `Target`
/// only while its field is focused in the key window, and a `Target` is
/// valid only for the registration that issued it. Delivery goes to exactly
/// that target or fails — it never follows the key window around, and never
/// diverts a dictation that started elsewhere.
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
        FocusedAXElement.setSkipsOwnWindows(true)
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
        FocusedAXElement.setSkipsOwnWindows(false)
    }

    /// The destination for a dictation that is ending now: non-nil only while
    /// the field is focused in the key window.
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
