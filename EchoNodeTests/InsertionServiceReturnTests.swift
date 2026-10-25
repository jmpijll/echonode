import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceReturnTests {
    @Test func returnFollowsASuccessfulInsertion() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered)
        #expect(platform.keyPresses == [KeyCodes.vKey, KeyCodes.returnKey])
    }

    @Test func noReturnWhenInsertionFailed() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(!delivered)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func noReturnWhenThePasteKeystrokeCouldNotBePosted() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.keyPressSucceeds = false

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(!delivered)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func noReturnWhenAnAccessibilityWriteLandedButTheAppIsNoLongerFrontmost() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: AXUIElementCreateSystemWide())

        #expect(delivered)
        #expect(platform.accessibilityWrites == ["dictated"])
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func enterOnlyDictationPressesReturnInTheCapturedApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        let delivered = await InsertionService(platform: platform)
            .deliver("", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered)
        #expect(platform.keyPresses == [KeyCodes.returnKey])
        #expect(platform.pasteboardChangeCount == 0)
    }

    @Test func enterOnlyDictationDoesNotPressReturnInAnotherApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func returnIsOnlyPostedWhenRequested() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        _ = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: false, targeting: "com.app", element: nil)

        #expect(platform.keyPresses == [KeyCodes.vKey])
    }
}
