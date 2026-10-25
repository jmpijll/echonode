import AppKit
import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceInProcessTests {
    private final class Received {
        var texts: [String] = []
    }

    private final class KeyBox {
        var window: NSWindow?
    }

    /// A sink whose field is focused in `field`, with `keyBox` standing in
    /// for `NSApp.keyWindow` (a headless test run has no real key window).
    private final class Fixture {
        let received = Received()
        let field = NSWindow()
        let other = NSWindow()
        let sink: InProcessTextSink
        let keyBox = KeyBox()

        init(focused: Bool = true) {
            let keyBox = keyBox
            sink = InProcessTextSink(keyWindow: { keyBox.window })
            keyBox.window = field
            let received = received
            sink.register { received.texts.append($0) }
            sink.attach(window: field)
            sink.setFieldFocused(focused)
        }

        deinit {
            MainActor.assumeIsolated { sink.unregister() }
        }
    }

    private func makeService(_ platform: FakeInsertionPlatform, sink: InProcessTextSink) -> InsertionService {
        InsertionService(platform: platform, inProcessSink: sink, ownBundleID: "com.echonode")
    }

    // MARK: Capturing the destination

    @Test func aFocusedFieldInTheKeyWindowIsCapturedWhenAimedAtEchoNode() {
        let fixture = Fixture()
        let service = makeService(FakeInsertionPlatform(), sink: fixture.sink)

        #expect(service.captureInProcessTarget(bundleID: "com.echonode") != nil)
    }

    @Test func anotherEchoNodeWindowBeingKeyIsNotCaptured() {
        let fixture = Fixture()
        fixture.keyBox.window = fixture.other
        let service = makeService(FakeInsertionPlatform(), sink: fixture.sink)

        #expect(service.captureInProcessTarget(bundleID: "com.echonode") == nil)
    }

    @Test func anUnfocusedFieldIsNotCaptured() {
        let fixture = Fixture(focused: false)
        let service = makeService(FakeInsertionPlatform(), sink: fixture.sink)

        #expect(service.captureInProcessTarget(bundleID: "com.echonode") == nil)
    }

    @Test func anotherAppIsNeverCaptured() {
        let fixture = Fixture()
        let service = makeService(FakeInsertionPlatform(), sink: fixture.sink)

        #expect(service.captureInProcessTarget(bundleID: "com.app") == nil)
        #expect(service.captureInProcessTarget(bundleID: nil) == nil)
    }

    // MARK: Delivering to the captured destination

    @Test func aCapturedTargetReceivesTheTextNotAccessibilityOrPaste() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        let service = makeService(platform, sink: fixture.sink)
        let target = service.captureInProcessTarget(bundleID: "com.echonode")

        let delivered = await service.deliver(
            "hello", pressReturn: true, targeting: "com.echonode", element: nil, inProcess: target
        )

        #expect(delivered)
        #expect(fixture.received.texts == ["hello"])
        #expect(platform.accessibilityWrites.isEmpty)
        #expect(platform.keyPresses.isEmpty)
    }

    /// Started in Try it, switched to Settings while transcribing: the text
    /// still goes to the field the user dictated into, not paste + Return
    /// into Settings.
    @Test func switchingToAnotherWindowDuringTranscriptionStillDeliversToTheField() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        let service = makeService(platform, sink: fixture.sink)
        let target = service.captureInProcessTarget(bundleID: "com.echonode")
        fixture.keyBox.window = fixture.other

        let delivered = await service.deliver(
            "hello", pressReturn: true, targeting: "com.echonode", element: nil, inProcess: target
        )

        #expect(delivered)
        #expect(fixture.received.texts == ["hello"])
        #expect(platform.keyPresses.isEmpty)
    }

    /// Started in Try it, onboarding closed mid-dictation: the delivery fails
    /// (History keeps the transcript) instead of pasting + Return elsewhere.
    @Test func closingTheFieldMidDictationFailsWithoutPasteOrReturn() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode", pasteboardString: "original")
        let fixture = Fixture()
        let service = makeService(platform, sink: fixture.sink)
        let target = service.captureInProcessTarget(bundleID: "com.echonode")
        fixture.sink.unregister()

        let delivered = await service.deliver(
            "hello", pressReturn: true, targeting: "com.echonode", element: nil, inProcess: target
        )

        #expect(!delivered)
        #expect(fixture.received.texts.isEmpty)
        #expect(platform.keyPresses.isEmpty)
        #expect(platform.accessibilityWrites.isEmpty)
        #expect(platform.pasteboardString == "original")
        #expect(platform.pasteboardChangeCount == 0)
    }

    @Test func aTargetFromAnEarlierRegistrationDoesNotDeliverToANewOne() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        let service = makeService(platform, sink: fixture.sink)
        let stale = service.captureInProcessTarget(bundleID: "com.echonode")
        fixture.sink.unregister()
        fixture.sink.register { fixture.received.texts.append($0) }

        let delivered = await service.deliver(
            "hello", pressReturn: false, targeting: "com.echonode", element: nil, inProcess: stale
        )

        #expect(!delivered)
        #expect(fixture.received.texts.isEmpty)
    }

    /// Started in Settings (field not the key window), switched to Try it
    /// while transcribing: the pinned AX element is used, never the sink.
    @Test func aDictationThatStartedElsewhereKeepsItsAccessibilityTarget() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        fixture.keyBox.window = fixture.other
        let service = makeService(platform, sink: fixture.sink)
        let target = service.captureInProcessTarget(bundleID: "com.echonode")
        fixture.keyBox.window = fixture.field

        let delivered = await service.deliver(
            "hello", pressReturn: false, targeting: "com.echonode", element: AXUIElementCreateSystemWide(), inProcess: target
        )

        #expect(target == nil)
        #expect(delivered)
        #expect(platform.accessibilityWrites == ["hello"])
        #expect(fixture.received.texts.isEmpty)
    }

    @Test func anEnterOnlyDictationIsConsumedWithoutSynthesizingReturn() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        let service = makeService(platform, sink: fixture.sink)
        let target = service.captureInProcessTarget(bundleID: "com.echonode")

        let delivered = await service.deliver(
            "", pressReturn: true, targeting: "com.echonode", element: nil, inProcess: target
        )

        #expect(delivered)
        #expect(fixture.received.texts.isEmpty)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func withoutATargetEchoNodeIsInsertedLikeAnyOtherApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")

        let method = await makeService(platform, sink: InProcessTextSink())
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
    }
}
