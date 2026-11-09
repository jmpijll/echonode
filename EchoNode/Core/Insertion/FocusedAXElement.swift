import AppKit
import ApplicationServices

/// Locates the system-wide focused UI element — shared by `InsertionService`
/// (writing text) and the context and selection readers.
@MainActor enum FocusedAXElement {
    /// EchoNode never reads or types into its own windows over Accessibility:
    /// the request would round-trip through our own main run loop and can
    /// stall until the AX messaging timeout. The scratchpad is the one window
    /// built to be dictated into (`ScratchpadPanel`); the onboarding field
    /// gets its text in-process (`InProcessTextSink`).
    static func current(timeout: Duration? = AccessibilityRequest.readLimit) -> AXUIElement? {
        if NSRunningApplication.current.isActive || NSApp.keyWindow?.isKeyWindow == true,
           !(NSApp.keyWindow is ScratchpadPanel) {
            return nil
        }
        let systemWide = AXUIElementCreateSystemWide()
        let result = AccessibilityRequest(element: systemWide, timeout: timeout).read(kAXFocusedUIElementAttribute)
        guard result.error == .success, let focusedRef = result.value, CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
        else { return nil }
        // Type checked above via CFGetTypeID, so the cast cannot fail.
        return (focusedRef as! AXUIElement) // swiftlint:disable:this force_cast
    }
}
