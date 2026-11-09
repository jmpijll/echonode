import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

@MainActor struct InsertionLatencyTests {
    private let text = String(repeating: "a", count: 600)

    @Test func sixHundredCharactersUseOneAXWriteAndNoTypingOrDelay() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target")
        let service = InsertionService(platform: platform)
        let delivery = await service.deliver(text, pressReturn: false, targeting: "com.target", element: AXUIElementCreateSystemWide())
        #expect(delivery.succeeded)
        #expect(platform.accessibilityWrites == [text])
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.sleepRequests.isEmpty)
    }

    @Test func pasteHasOneKeyPairAndOneFixedRestoreDelayRegardlessOfLength() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target", pasteboardString: "original")
        platform.accessibilityAccepts = false
        let service = InsertionService(platform: platform)
        let delivery = await service.deliver(text, pressReturn: false, targeting: "com.target", element: AXUIElementCreateSystemWide())
        #expect(delivery.succeeded)
        #expect(platform.keyPresses == [KeyCodes.vKey])
        #expect(platform.sleepRequests == [400])
        #expect(platform.pasteboardString == "original")
    }

    @Test func aTimedOutWriteIsConfirmedAtItsOriginalSelectionWithoutDuplicatingText() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target", pasteboardString: "original")
        platform.accessibilityWriteIsUncertain = true
        platform.field = FieldSnapshot(text: "prefix old suffix", selection: NSRange(location: 7, length: 3))
        let service = InsertionService(platform: platform)
        let delivery = await service.deliver(text, pressReturn: false, targeting: "com.target", element: AXUIElementCreateSystemWide())
        #expect(delivery == .delivered(via: .accessibility))
        #expect(platform.field?.text == "prefix " + text + " suffix")
        #expect(platform.accessibilityWrites == [text])
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.sleepRequests.isEmpty)
        #expect(platform.pasteboardString == "original")
        #expect(platform.snapshotTimeouts == [.milliseconds(100), .milliseconds(100)])
    }

    @Test func unverifiedTimeoutCopiesForManualPasteAndNeverPastesOrReturns() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target", pasteboardString: "original")
        platform.accessibilityWriteIsUncertain = true
        platform.uncertainWriteApplies = false
        // Finding the text elsewhere is not proof that this insertion landed.
        let original = FieldSnapshot(text: "already " + text, selection: NSRange(location: 0, length: 0))
        platform.field = original
        let service = InsertionService(platform: platform)
        let delivery = await service.deliver(text, pressReturn: true, targeting: "com.target", element: AXUIElementCreateSystemWide())
        #expect(delivery == .copiedToClipboard)
        #expect(!delivery.succeeded)
        #expect(delivery.hudFlash == .copiedToClipboard)
        #expect(platform.field == original)
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.sleepRequests.isEmpty)
        #expect(platform.pasteboardString == text)
        #expect(platform.pasteboardChangeCount == 1, "The transcript is left on the clipboard, not restored")
        #expect(platform.snapshotTimeouts.last == .milliseconds(100))
    }

    @Test func aProtectedOrUnreadableFieldCannotBeConfirmedByReadingItsValue() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target")
        platform.accessibilityWriteIsUncertain = true
        platform.secureAnswer = .unknown
        platform.field = FieldSnapshot(text: "private", selection: NSRange(location: 7, length: 0))
        let delivery = await InsertionService(platform: platform).deliver(
            text, pressReturn: true, targeting: "com.target", element: AXUIElementCreateSystemWide()
        )
        #expect(delivery == .copiedToClipboard)
        #expect(platform.pasteboardString == text)
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.snapshotRequests.count == 1, "Without a safe before snapshot no readback can prove delivery")
    }

    @Test func aFastCannotCompleteStillUsesTheExistingPasteFallback() async {
        var now = ContinuousClock.now
        let fastFailure = AccessibilityRequest.attemptWrite(
            element: AXUIElementCreateSystemWide(), now: { now }, configure: { _, _ in .success },
            isSettable: { settable in settable = true
                return .success
            },
            set: { now = now.advanced(by: .milliseconds(10))
                return .cannotComplete
            }
        )
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target", pasteboardString: "original")
        platform.accessibilityWriteResultOverride = fastFailure
        let delivery = await InsertionService(platform: platform).deliver(
            text, pressReturn: false, targeting: "com.target", element: AXUIElementCreateSystemWide()
        )
        #expect(delivery == .delivered(via: .clipboardPaste))
        #expect(platform.keyPresses == [KeyCodes.vKey])
        #expect(platform.sleepRequests == [400])
        #expect(platform.pasteboardString == "original")
    }
}
