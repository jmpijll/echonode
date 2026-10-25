import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceReturnTests {
    @Test func returnFollowsASuccessfulInsertion() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered.succeeded)
        #expect(platform.keyPresses == [KeyCodes.vKey, KeyCodes.returnKey])
    }

    @Test func noReturnWhenInsertionFailed() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(!delivered.succeeded)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func noReturnWhenThePasteKeystrokeCouldNotBePosted() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.keyPressSucceeds = false

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: nil)

        #expect(!delivered.succeeded)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func noReturnWhenAnAccessibilityWriteLandedButTheAppIsNoLongerFrontmost() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: true, targeting: "com.app", element: AXUIElementCreateSystemWide())

        #expect(delivered.succeeded)
        #expect(platform.accessibilityWrites == ["dictated"])
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func enterOnlyDictationPressesReturnInTheCapturedApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        let delivered = await InsertionService(platform: platform)
            .deliver("", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered.succeeded)
        #expect(platform.keyPresses == [KeyCodes.returnKey])
        #expect(platform.pasteboardChangeCount == 0)
    }

    @Test func enterOnlyDictationDoesNotPressReturnInAnotherApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.other")

        let delivered = await InsertionService(platform: platform)
            .deliver("", pressReturn: true, targeting: "com.app", element: nil)

        #expect(delivered.succeeded)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func returnIsOnlyPostedWhenRequested() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")

        _ = await InsertionService(platform: platform)
            .deliver("dictated", pressReturn: false, targeting: "com.app", element: nil)

        #expect(platform.keyPresses == [KeyCodes.vKey])
    }

    @Test func deliveryReportsTheMethodThatLanded() async {
        let paste = FakeInsertionPlatform(frontmostBundleID: "com.app")
        let viaPaste = await InsertionService(platform: paste)
            .deliver("dictated", pressReturn: false, targeting: "com.app", element: nil)
        #expect(viaPaste == .delivered(via: .clipboardPaste))

        let direct = FakeInsertionPlatform(frontmostBundleID: "com.app")
        let viaAccessibility = await InsertionService(platform: direct)
            .deliver("dictated", pressReturn: false, targeting: "com.app", element: AXUIElementCreateSystemWide())
        #expect(viaAccessibility == .delivered(via: .accessibility))

        let stranded = FakeInsertionPlatform(frontmostBundleID: "com.other")
        let failed = await InsertionService(platform: stranded)
            .deliver("dictated", pressReturn: false, targeting: "com.app", element: nil)
        #expect(failed == .failed)

        let enterOnly = await InsertionService(platform: FakeInsertionPlatform(frontmostBundleID: "com.app"))
            .deliver("", pressReturn: true, targeting: "com.app", element: nil)
        #expect(enterOnly == .delivered(via: nil))
    }
}
