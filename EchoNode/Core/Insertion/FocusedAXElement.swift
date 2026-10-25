import AppKit
import ApplicationServices
import Synchronization

/// Locates the system-wide focused UI element — shared by `InsertionService`
/// (writing text) and the M6 context reader (reading surrounding text for
/// AI polish).
nonisolated enum FocusedAXElement {
    /// While set (an `InProcessTextSink` is accepting), reads return `nil`
    /// whenever EchoNode itself is the active app — see that type for why AX
    /// calls into our own windows are avoided.
    private static let skipsOwnWindows = Mutex(false)

    static func setSkipsOwnWindows(_ skips: Bool) {
        skipsOwnWindows.withLock { $0 = skips }
    }

    static func current() -> AXUIElement? {
        if skipsOwnWindows.withLock({ $0 }), NSRunningApplication.current.isActive {
            return nil
        }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
        else {
            return nil
        }
        // Type checked above via CFGetTypeID, so the cast cannot fail.
        return (focusedRef as! AXUIElement) // swiftlint:disable:this force_cast
    }

    /// The focused element's current text value, if it exposes one — used as
    /// context so AI polish (M6) can continue a sentence naturally. Capped
    /// to avoid feeding an oversized document into the model prompt.
    static func currentFieldText(maxLength: Int = 2000) -> String? {
        guard let element = current() else { return nil }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let text = valueRef as? String, !text.isEmpty
        else {
            return nil
        }
        return String(text.suffix(maxLength))
    }

    /// The focused element's currently selected text, or `nil` when nothing
    /// is selected — the input Command Mode (M7) rewrites. A read of
    /// `kAXSelectedTextAttribute`, symmetric with `InsertionService`'s
    /// existing write of the same attribute.
    static func currentSelection() -> String? {
        guard let element = current() else { return nil }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &valueRef) == .success,
              let text = valueRef as? String, !text.isEmpty
        else {
            return nil
        }
        return text
    }
}
