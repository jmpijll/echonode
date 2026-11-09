import AppKit
import ApplicationServices

/// The system surface `InsertionService` drives — frontmost app, the
/// Accessibility write, the general pasteboard, synthesized key events, and
/// the paste-settle delay — behind one seam so tests can substitute fakes
/// and never touch the real clipboard or post real events.
@MainActor protocol InsertionPlatform {
    var frontmostBundleID: String? { get }
    /// Whether the string was inserted, rejected, or its delivery is unknown after a timed-out reply.
    func setSelectedText(_ text: String, on element: AXUIElement) -> AccessibilityWriteResult
    /// `element`'s text and selection, or `nil` when it exposes no readable
    /// value (or is a secure field).
    func fieldSnapshot(of element: AXUIElement) -> FieldSnapshot?
    /// One bounded security/value/selection operation, for uncertain-delivery verification.
    func fieldSnapshot(of element: AXUIElement, timeout: Duration) -> FieldSnapshot?
    /// The system-wide focused element, or `nil` when none is readable or EchoNode
    /// itself is in front (except for the scratchpad).
    func focusedElement() -> AXUIElement?
    /// Whether `element` is a password field, `.unknown` when that can't be
    /// told. Asked before anything else is read from an element: a secure
    /// field reports the length of its content through its selection range
    /// even though its value reads back empty. Only `.notSecure` allows reading.
    func secureVerdict(of element: AXUIElement) -> SecureVerdict
    /// `element`'s text value alone, or `nil` when it has none.
    func fieldText(of element: AXUIElement) -> String?
    /// The text selected in `element`, or `nil` when nothing is selected.
    func selectedText(of element: AXUIElement) -> String?
    /// The process that owns `element`, or `nil` when it can't be told. The
    /// frontmost app's bundle ID is not proof of ownership: an accessory app's
    /// own window (the scratchpad) can hold focus while another app is still
    /// reported frontmost.
    func owningProcessID(of element: AXUIElement) -> pid_t?
    /// Whether `element` is the system-wide focused element right now.
    func isFocused(_ element: AXUIElement) -> Bool
    /// Whether `element`'s selection was moved to `range` (UTF-16 offsets).
    func setSelection(_ range: NSRange, on element: AXUIElement) -> Bool
    var pasteboardString: String? { get }
    /// Bumped by the system on every pasteboard write, ours or anyone else's.
    var pasteboardChangeCount: Int { get }
    /// Replaces the pasteboard contents; a `nil` string just clears it.
    func replacePasteboard(with string: String?)
    /// Whether the key down/up pair could be created and posted.
    func postKeyPress(_ keyCode: CGKeyCode, flags: CGEventFlags) -> Bool
    func sleep(milliseconds: Int) async
}

extension InsertionPlatform {
    func fieldSnapshot(of element: AXUIElement, timeout _: Duration) -> FieldSnapshot? {
        fieldSnapshot(of: element)
    }
}

struct SystemInsertionPlatform: InsertionPlatform {
    private let readTimeout: Duration?

    init(readTimeout: Duration? = AccessibilityRequest.readLimit) {
        self.readTimeout = readTimeout
    }

    var frontmostBundleID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func setSelectedText(_ text: String, on element: AXUIElement) -> AccessibilityWriteResult {
        AccessibilityRequest.attemptWrite(element: element, isSettable: {
            AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &$0)
        }, set: {
            AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
        })
    }

    func fieldSnapshot(of element: AXUIElement) -> FieldSnapshot? {
        snapshot(of: element, timeout: readTimeout)
    }

    func fieldSnapshot(of element: AXUIElement, timeout: Duration) -> FieldSnapshot? {
        snapshot(of: element, timeout: timeout)
    }

    private func snapshot(of element: AXUIElement, timeout: Duration?) -> FieldSnapshot? {
        let request = AccessibilityRequest(element: element, timeout: timeout)
        guard verdict(using: request).allowsReading else { return nil }
        let value = request.read(kAXValueAttribute)
        guard value.error == .success, let text = value.value as? String else { return nil }
        let selection = request.read(kAXSelectedTextRangeAttribute)
        guard selection.error == .success, let rangeRef = selection.value, CFGetTypeID(rangeRef) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        // Type checked above via CFGetTypeID, so the cast cannot fail.
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil }
        let snapshot = FieldSnapshot(text: text, selection: NSRange(location: range.location, length: range.length))
        return snapshot.hasValidSelection ? snapshot : nil
    }

    func focusedElement() -> AXUIElement? {
        FocusedAXElement.current(timeout: readTimeout)
    }

    func secureVerdict(of element: AXUIElement) -> SecureVerdict {
        verdict(using: AccessibilityRequest(element: element, timeout: readTimeout))
    }

    private func verdict(using request: AccessibilityRequest) -> SecureVerdict {
        SecureFieldClassifier.verdict { request.read($0) }
    }

    func fieldText(of element: AXUIElement) -> String? {
        let result = AccessibilityRequest(element: element, timeout: readTimeout).read(kAXValueAttribute)
        return result.error == .success ? result.value as? String : nil
    }

    func selectedText(of element: AXUIElement) -> String? {
        let result = AccessibilityRequest(element: element, timeout: readTimeout).read(kAXSelectedTextAttribute)
        return result.error == .success ? result.value as? String : nil
    }

    func owningProcessID(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    func isFocused(_ element: AXUIElement) -> Bool {
        guard let focused = FocusedAXElement.current() else { return false }
        return CFEqual(focused, element)
    }

    func setSelection(_ range: NSRange, on element: AXUIElement) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AccessibilityRequest.attemptWrite(element: element, isSettable: {
            AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &$0)
        }, set: {
            AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
        }) == .inserted
    }

    var pasteboardString: String? {
        NSPasteboard.general.string(forType: .string)
    }

    var pasteboardChangeCount: Int {
        NSPasteboard.general.changeCount
    }

    func replacePasteboard(with string: String?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let string {
            pasteboard.setString(string, forType: .string)
        }
    }

    func postKeyPress(_ keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    func sleep(milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

/// A text field's content and selection at one moment. `selection` counts
/// UTF-16 units, the unit Accessibility ranges use.
struct FieldSnapshot: Equatable {
    let text: String
    let selection: NSRange

    /// Whether `selection` lies inside `text`. Accessibility reports whatever
    /// the app says, including negative values and `NSNotFound`; using such a
    /// range raises an Objective-C exception, so every range from outside is
    /// checked here first, without arithmetic that could overflow.
    var hasValidSelection: Bool {
        let count = text.utf16.count
        return selection.location >= 0 && selection.length >= 0
            && selection.location <= count && selection.length <= count - selection.location
    }

    /// Compares the text unit by unit: Swift's own `String ==` treats
    /// canonically equivalent spellings as equal, which would let a changed
    /// field pass as unchanged.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection && lhs.text.utf16.elementsEqual(rhs.text.utf16)
    }
}
