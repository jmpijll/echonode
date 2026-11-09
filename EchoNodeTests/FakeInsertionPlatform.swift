import ApplicationServices
@testable import EchoNode
import Foundation

/// In-memory stand-in for the system surface `InsertionService` drives: a
/// pasteboard with a real change counter, a scripted frontmost app, and a
/// log of posted key presses. `onSleep` runs mid-"delay" so a test can
/// simulate the user copying something while a paste settles.
@MainActor final class FakeInsertionPlatform: InsertionPlatform {
    var frontmostBundleID: String?
    var accessibilityAccepts = true
    var accessibilityWriteIsUncertain = false
    var accessibilityWriteResultOverride: AccessibilityWriteResult?
    var uncertainWriteApplies = true
    var keyPressSucceeds = true
    var onSleep: (() -> Void)?

    /// A simulated text field. When set, `setSelectedText` edits it for real
    /// (replacing the selection, leaving the caret after the new text), and
    /// `fieldSnapshot`/`setSelection` read and move it.
    var field: FieldSnapshot?
    var focusedElementMatches = true
    /// What `focusedElement()` returns; `nil` models nothing readable focused.
    var focusedElementValue: AXUIElement? = AXUIElementCreateSystemWide()
    /// What `selectedText(of:)` returns.
    var selectedTextValue: String?
    /// What `secureVerdict(of:)` answers for every element.
    var secureAnswer = SecureVerdict.notSecure
    /// Every read, in order: "verdict", "text", "snapshot".
    private(set) var readLog: [String] = []
    /// How many times a field's value was read.
    private(set) var valueReads = 0
    /// Which process owns every element; `nil` models an unreadable owner.
    var elementProcessID: pid_t? = FakeInsertionPlatform.otherAppProcessID
    static let otherAppProcessID: pid_t = 4242
    static let echoNodeProcessID: pid_t = 1111
    var selectionAccepts = true
    /// Runs inside `setSelection`, to simulate the world moving on while
    /// Accessibility is busy.
    var onSetSelection: (() -> Void)?

    private(set) var pasteboardString: String?
    private(set) var pasteboardChangeCount = 0
    private(set) var accessibilityWrites: [String] = []
    private(set) var selectionRequests: [NSRange] = []
    /// Every element whose text was read, in order.
    private(set) var snapshotRequests: [AXUIElement] = []
    private(set) var snapshotTimeouts: [Duration] = []

    func resetReadLog() {
        snapshotRequests.removeAll()
        readLog.removeAll()
    }

    private(set) var keyPresses: [CGKeyCode] = []

    init(frontmostBundleID: String? = nil, pasteboardString: String? = nil) {
        self.frontmostBundleID = frontmostBundleID
        self.pasteboardString = pasteboardString
    }

    func setSelectedText(_ text: String, on _: AXUIElement) -> AccessibilityWriteResult {
        guard accessibilityAccepts else { return .unavailable }
        accessibilityWrites.append(text)
        let result = accessibilityWriteResultOverride ?? (accessibilityWriteIsUncertain ? .uncertain : .inserted)
        if result == .inserted || (result == .uncertain && uncertainWriteApplies), let current = field, current.hasValidSelection {
            let edited = (current.text as NSString).replacingCharacters(in: current.selection, with: text)
            field = FieldSnapshot(text: edited, selection: NSRange(location: current.selection.location + text.utf16.count, length: 0))
        }
        return result
    }

    func fieldSnapshot(of element: AXUIElement) -> FieldSnapshot? {
        snapshotRequests.append(element)
        readLog.append("snapshot")
        return secureAnswer.allowsReading ? field : nil
    }

    func fieldSnapshot(of element: AXUIElement, timeout: Duration) -> FieldSnapshot? {
        snapshotTimeouts.append(timeout)
        return fieldSnapshot(of: element)
    }

    func focusedElement() -> AXUIElement? {
        focusedElementValue
    }

    func secureVerdict(of _: AXUIElement) -> SecureVerdict {
        readLog.append("verdict")
        return secureAnswer
    }

    func fieldText(of _: AXUIElement) -> String? {
        valueReads += 1
        readLog.append("text")
        return field?.text
    }

    func selectedText(of _: AXUIElement) -> String? {
        readLog.append("selection")
        return selectedTextValue
    }

    func owningProcessID(of _: AXUIElement) -> pid_t? {
        elementProcessID
    }

    func isFocused(_: AXUIElement) -> Bool {
        focusedElementMatches
    }

    func setSelection(_ range: NSRange, on _: AXUIElement) -> Bool {
        selectionRequests.append(range)
        onSetSelection?()
        guard selectionAccepts, let current = field else { return false }
        field = FieldSnapshot(text: current.text, selection: range)
        return true
    }

    func replacePasteboard(with string: String?) {
        pasteboardString = string
        pasteboardChangeCount += 1
    }

    func postKeyPress(_ keyCode: CGKeyCode, flags _: CGEventFlags) -> Bool {
        guard keyPressSucceeds else { return false }
        keyPresses.append(keyCode)
        return true
    }

    private(set) var sleepRequests: [Int] = []

    func sleep(milliseconds: Int) async {
        sleepRequests.append(milliseconds)
        onSleep?()
    }

    /// A user copy from outside this app — changes the string and the counter.
    func userCopies(_ string: String) {
        replacePasteboard(with: string)
    }
}

/// Physical key codes `InsertionService` posts — duplicated here so a
/// change to the production constants fails these tests rather than
/// silently following them.
enum KeyCodes {
    static let vKey: CGKeyCode = 9
    static let returnKey: CGKeyCode = 36
}
