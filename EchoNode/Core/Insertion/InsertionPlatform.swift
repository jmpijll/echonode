import AppKit
import ApplicationServices

/// The system surface `InsertionService` drives — frontmost app, the
/// Accessibility write, the general pasteboard, synthesized key events, and
/// the paste-settle delay — behind one seam so tests can substitute fakes
/// and never touch the real clipboard or post real events.
@MainActor protocol InsertionPlatform {
    var frontmostBundleID: String? { get }
    /// Whether the string was written into `element`'s selection.
    func setSelectedText(_ text: String, on element: AXUIElement) -> Bool
    var pasteboardString: String? { get }
    /// Bumped by the system on every pasteboard write, ours or anyone else's.
    var pasteboardChangeCount: Int { get }
    /// Replaces the pasteboard contents; a `nil` string just clears it.
    func replacePasteboard(with string: String?)
    /// Whether the key down/up pair could be created and posted.
    func postKeyPress(_ keyCode: CGKeyCode, flags: CGEventFlags) -> Bool
    func sleep(milliseconds: Int) async
}

struct SystemInsertionPlatform: InsertionPlatform {
    var frontmostBundleID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func setSelectedText(_ text: String, on element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue
        else {
            return false
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success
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
