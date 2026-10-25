import AppKit

/// A text field inside one of EchoNode's own windows that wants dictated text
/// delivered directly, in-process. Used by onboarding's "Try it" step.
///
/// Going through Accessibility or the clipboard for a field in our own
/// process makes the request round-trip through our own main run loop, which
/// can stall until the AX messaging timeout, and it relies on an
/// accessory-policy app actually being frontmost. A sink that is accepting
/// skips both: `InsertionService` hands the text to `receiver`, and
/// `FocusedAXElement` stops reading our own windows.
///
/// It accepts only while its field is focused in its window and that window
/// is the key window, so text dictated into another EchoNode window (Settings
/// opened while onboarding is minimized, say) takes the normal path instead
/// of landing in a hidden field.
@MainActor final class InProcessTextSink {
    private var receiver: ((String) -> Void)?
    private weak var window: NSWindow?
    private var fieldFocused = false
    private var observers: [NSObjectProtocol] = []
    private let keyWindow: () -> NSWindow?

    init(keyWindow: @escaping () -> NSWindow? = { NSApp.keyWindow }) {
        self.keyWindow = keyWindow
    }

    var isRegistered: Bool {
        receiver != nil
    }

    /// Whether `deliver` would hand text to the field right now.
    var isAccepting: Bool {
        guard receiver != nil, fieldFocused, let window else { return false }
        return keyWindow() === window
    }

    func register(_ receiver: @escaping (String) -> Void) {
        self.receiver = receiver
        let center = NotificationCenter.default
        observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    func attach(window: NSWindow?) {
        self.window = window
        refresh()
    }

    func setFieldFocused(_ focused: Bool) {
        fieldFocused = focused
        refresh()
    }

    func unregister() {
        receiver = nil
        window = nil
        fieldFocused = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        refresh()
    }

    /// Hands `text` to the field; `false` when the sink isn't accepting.
    func deliver(_ text: String) -> Bool {
        guard isAccepting, let receiver else { return false }
        receiver(text)
        return true
    }

    private func refresh() {
        FocusedAXElement.setSkipsOwnWindows(isAccepting)
    }
}
