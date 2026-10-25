import Synchronization

/// A text field inside EchoNode's own windows that wants dictated text
/// delivered directly, in-process. Used by onboarding's "Try it" step.
///
/// Going through Accessibility or the clipboard for a field in our own
/// process makes the request round-trip through our own main run loop, which
/// can stall until the AX messaging timeout, and it relies on an
/// accessory-policy app actually being frontmost. A registered sink skips
/// both: `InsertionService` hands the text to `receiver`, and
/// `FocusedAXElement` stops reading our own windows while one is registered.
@MainActor final class InProcessTextSink {
    private var receiver: ((String) -> Void)?

    var isRegistered: Bool {
        receiver != nil
    }

    func register(_ receiver: @escaping (String) -> Void) {
        self.receiver = receiver
        FocusedAXElement.setSkipsOwnWindows(true)
    }

    func unregister() {
        receiver = nil
        FocusedAXElement.setSkipsOwnWindows(false)
    }

    /// Hands `text` to the registered field; `false` when none is registered.
    func deliver(_ text: String) -> Bool {
        guard let receiver else { return false }
        receiver(text)
        return true
    }
}
