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

    @Test func aTimedOutWriteCannotBeDuplicatedByPasteOrSubmitTheField() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.target", pasteboardString: "original")
        platform.accessibilityWriteIsUncertain = true
        platform.field = FieldSnapshot(text: "", selection: NSRange(location: 0, length: 0))
        let service = InsertionService(platform: platform)
        let delivery = await service.deliver(text, pressReturn: true, targeting: "com.target", element: AXUIElementCreateSystemWide())
        #expect(!delivery.succeeded)
        #expect(platform.field?.text == text, "The fake models a write that applied despite its timed-out reply")
        #expect(platform.accessibilityWrites == [text])
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.sleepRequests.isEmpty)
        #expect(platform.pasteboardString == "original")
    }
}
