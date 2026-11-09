import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceClipboardTests {
    private func pasteOnly(_ platform: FakeInsertionPlatform) -> InsertionService {
        // No pinned element, so the accessibility strategy has nothing to
        // target and insertion falls through to clipboard paste.
        InsertionService(platform: platform)
    }

    @Test func successfulPasteRestoresThePreviousClipboard() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        let method = await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(method == .delivered(via: .clipboardPaste))
        #expect(platform.keyPresses == [KeyCodes.vKey])
        #expect(platform.pasteboardString == "original")
    }

    @Test func pasteboardHoldsTheTranscriptWhileThePasteSettles() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        var duringDelay: String?
        platform.onSleep = { duringDelay = platform.pasteboardString }

        await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(duringDelay == "dictated")
    }

    @Test func eventFailureRestoresThePreviousClipboard() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        platform.keyPressSucceeds = false

        let method = await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(method == .failed)
        #expect(platform.pasteboardString == "original")
    }

    @Test func eventFailureWithAnEmptyClipboardLeavesItEmpty() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: nil)
        platform.keyPressSucceeds = false

        await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(platform.pasteboardString == nil)
    }

    @Test func clipboardCopiedDuringTheDelayIsNotOverwritten() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        platform.onSleep = { platform.userCopies("copied meanwhile") }

        let method = await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(method == .delivered(via: .clipboardPaste))
        #expect(platform.pasteboardString == "copied meanwhile")
    }

    @Test func changedFrontmostAppNeverTouchesTheClipboard() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other", pasteboardString: "original")
        let startingChangeCount = platform.pasteboardChangeCount

        let method = await pasteOnly(platform).insert("dictated", targeting: "com.app", element: nil)

        #expect(method == .failed)
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.pasteboardChangeCount == startingChangeCount)
        #expect(platform.pasteboardString == "original")
    }

    @Test func accessibilityInsertionLeavesTheClipboardAlone() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        let startingChangeCount = platform.pasteboardChangeCount

        let method = await InsertionService(platform: platform)
            .insert("dictated", targeting: "com.app", element: AXUIElementCreateSystemWide())

        #expect(method == .delivered(via: .accessibility))
        #expect(platform.accessibilityWrites == ["dictated"])
        #expect(platform.pasteboardChangeCount == startingChangeCount)
    }

    @Test func rejectedAccessibilityWriteFallsBackToPaste() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "original")
        platform.accessibilityAccepts = false

        let method = await InsertionService(platform: platform)
            .insert("dictated", targeting: "com.app", element: AXUIElementCreateSystemWide())

        #expect(method == .delivered(via: .clipboardPaste))
        #expect(platform.pasteboardString == "original")
    }
}
