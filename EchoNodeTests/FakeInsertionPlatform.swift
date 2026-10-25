import ApplicationServices
@testable import EchoNode

/// In-memory stand-in for the system surface `InsertionService` drives: a
/// pasteboard with a real change counter, a scripted frontmost app, and a
/// log of posted key presses. `onSleep` runs mid-"delay" so a test can
/// simulate the user copying something while a paste settles.
@MainActor final class FakeInsertionPlatform: InsertionPlatform {
    var frontmostBundleID: String?
    var accessibilityAccepts = true
    var keyPressSucceeds = true
    var onSleep: (() -> Void)?

    private(set) var pasteboardString: String?
    private(set) var pasteboardChangeCount = 0
    private(set) var accessibilityWrites: [String] = []
    private(set) var keyPresses: [CGKeyCode] = []

    init(frontmostBundleID: String? = nil, pasteboardString: String? = nil) {
        self.frontmostBundleID = frontmostBundleID
        self.pasteboardString = pasteboardString
    }

    func setSelectedText(_ text: String, on _: AXUIElement) -> Bool {
        guard accessibilityAccepts else { return false }
        accessibilityWrites.append(text)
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

    func sleep(milliseconds _: Int) async {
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
