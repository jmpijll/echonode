import AppKit
import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceInProcessTests {
    private final class Received {
        var texts: [String] = []
    }

    /// A sink whose field is focused in `field`, with `keyWindow` standing in
    /// for `NSApp.keyWindow` (a headless test run has no real key window).
    private final class Fixture {
        let received = Received()
        let field = NSWindow()
        let other = NSWindow()
        let sink: InProcessTextSink
        private let keyBox = KeyBox()

        init(focused: Bool = true) {
            let keyBox = keyBox
            sink = InProcessTextSink(keyWindow: { keyBox.window })
            keyBox.window = field
            let received = received
            sink.register { received.texts.append($0) }
            sink.attach(window: field)
            sink.setFieldFocused(focused)
        }

        func makeKey(_ window: NSWindow?) {
            keyBox.window = window
        }

        deinit {
            MainActor.assumeIsolated { sink.unregister() }
        }
    }

    private final class KeyBox {
        var window: NSWindow?
    }

    private func makeService(_ platform: FakeInsertionPlatform, sink: InProcessTextSink) -> InsertionService {
        InsertionService(platform: platform, inProcessSink: sink, ownBundleID: "com.echonode")
    }

    @Test func textAimedAtEchoNodeGoesToTheFocusedFieldNotAccessibilityOrPaste() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()

        let method = await makeService(platform, sink: fixture.sink)
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .inProcess)
        #expect(fixture.received.texts == ["hello"])
        #expect(platform.accessibilityWrites.isEmpty)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func anotherEchoNodeWindowBeingKeyDoesNotDeliverToTheSink() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        fixture.makeKey(fixture.other)

        let method = await makeService(platform, sink: fixture.sink)
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
        #expect(fixture.received.texts.isEmpty)
    }

    @Test func noKeyWindowAtAllDoesNotDeliverToTheSink() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()
        fixture.makeKey(nil)

        let method = await makeService(platform, sink: fixture.sink)
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
        #expect(fixture.received.texts.isEmpty)
    }

    @Test func anUnfocusedFieldDoesNotAcceptText() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture(focused: false)

        let method = await makeService(platform, sink: fixture.sink)
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
        #expect(fixture.received.texts.isEmpty)
    }

    @Test func textAimedAtAnotherAppIgnoresTheSink() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        let fixture = Fixture()

        let method = await makeService(platform, sink: fixture.sink)
            .insert("hello", targeting: "com.app", element: nil)

        #expect(method == .clipboardPaste)
        #expect(fixture.received.texts.isEmpty)
    }

    @Test func withoutARegisteredSinkEchoNodeIsInsertedLikeAnyOtherApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")

        let method = await makeService(platform, sink: InProcessTextSink())
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
    }

    @Test func noReturnKeystrokeFollowsAnInProcessDelivery() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()

        let delivered = await makeService(platform, sink: fixture.sink)
            .deliver("hello", pressReturn: true, targeting: "com.echonode", element: nil)

        #expect(delivered)
        #expect(fixture.received.texts == ["hello"])
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func anEnterOnlyDictationIsConsumedWithoutSynthesizingReturn() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let fixture = Fixture()

        let delivered = await makeService(platform, sink: fixture.sink)
            .deliver("", pressReturn: true, targeting: "com.echonode", element: nil)

        #expect(delivered)
        #expect(fixture.received.texts.isEmpty)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func unregisteringStopsDelivery() {
        let fixture = Fixture()
        fixture.sink.unregister()

        #expect(!fixture.sink.isRegistered)
        #expect(!fixture.sink.deliver("hello"))
    }
}
