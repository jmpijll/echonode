#if DEBUG
    import AppKit
    import ApplicationServices

    /// Measures the insertion service's direct-write plumbing in memory.
    /// No Accessibility request, pasteboard access or key event is performed.
    @MainActor final class LatencyInsertionPlatform: InsertionPlatform {
        let element = AXUIElementCreateApplication(getpid())
        let frontmostBundleID: String? = "EchoNodeLatency.Target"
        private(set) var text = ""
        var pasteboardString: String? {
            nil
        }

        var pasteboardChangeCount: Int {
            0
        }

        func setSelectedText(_ text: String, on _: AXUIElement) -> AccessibilityWriteResult {
            self.text = text
            return .inserted
        }

        func fieldSnapshot(of _: AXUIElement) -> FieldSnapshot? {
            nil
        }

        func focusedElement() -> AXUIElement? {
            element
        }

        func secureVerdict(of _: AXUIElement) -> SecureVerdict {
            .notSecure
        }

        func fieldText(of _: AXUIElement) -> String? {
            text
        }

        func selectedText(of _: AXUIElement) -> String? {
            nil
        }

        func owningProcessID(of _: AXUIElement) -> pid_t? {
            getpid()
        }

        func isFocused(_: AXUIElement) -> Bool {
            true
        }

        func setSelection(_: NSRange, on _: AXUIElement) -> Bool {
            false
        }

        func replacePasteboard(with _: String?) {}
        func postKeyPress(_: CGKeyCode, flags _: CGEventFlags) -> Bool {
            false
        }

        func sleep(milliseconds _: Int) async {}
    }
#endif
