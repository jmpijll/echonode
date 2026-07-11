import AppKit
import ApplicationServices

/// Delivers transcribed text into the focused element of the frontmost app,
/// per ADR 0004: Accessibility direct insertion first, clipboard paste as
/// the universal fallback. Both require Accessibility trust, which the app
/// already needs for the Fn hotkey.
@MainActor final class InsertionService {
    /// Physical position of the "V" key on an ANSI keyboard — stable across
    /// layouts for a positional shortcut like ⌘V, so no Carbon import needed
    /// just for `kVK_ANSI_V`.
    private static let vKeyCode: CGKeyCode = 9

    @discardableResult
    func insert(_ text: String, targeting bundleID: String?) async -> InsertionMethod? {
        for strategy in InsertionStrategySelector.strategies(forBundleID: bundleID) {
            switch strategy {
            case .accessibility:
                if insertViaAccessibility(text) {
                    return .accessibility
                }
            case .clipboardPaste:
                if await insertViaClipboardPaste(text) {
                    return .clipboardPaste
                }
            }
        }
        return nil
    }

    /// Replaces the system's focused element's selection with `text` —
    /// inserts at the caret when the selection is collapsed. Simpler and
    /// more broadly supported across app frameworks than manipulating the
    /// full field value plus a selection range.
    private func insertViaAccessibility(_ text: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
        else {
            return false
        }
        // Type checked above via CFGetTypeID, so the cast cannot fail.
        let element = focusedRef as! AXUIElement // swiftlint:disable:this force_cast

        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue
        else {
            return false
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success
    }

    /// Saves the pasteboard's string contents, places the transcript, sends
    /// ⌘V, then restores the previous string after a delay long enough for
    /// the target app to have read the paste.
    ///
    /// Only the string type is preserved — a clipboard holding rich content
    /// (an image, a file) loses that non-string data across a dictation.
    /// Documented limitation (docs/HANDOFF.md); revisit if it bites in practice.
    private func insertViaClipboardPaste(_ text: String) async -> Bool {
        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard sendCommandV() else { return false }

        try? await Task.sleep(for: .milliseconds(400))
        pasteboard.clearContents()
        if let previousString {
            pasteboard.setString(previousString, forType: .string)
        }
        return true
    }

    private func sendCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: false)
        else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
