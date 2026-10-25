import ApplicationServices
@testable import EchoNode
import Testing

@MainActor
struct InsertionServiceInProcessTests {
    private final class Received {
        var texts: [String] = []
    }

    private func makeService(
        _ platform: FakeInsertionPlatform, sink: InProcessTextSink, ownBundleID: String? = "com.echonode"
    ) -> InsertionService {
        InsertionService(platform: platform, inProcessSink: sink, ownBundleID: ownBundleID)
    }

    @Test func textAimedAtEchoNodeGoesToTheRegisteredSinkNotAccessibilityOrPaste() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let sink = InProcessTextSink()
        let received = Received()
        sink.register { received.texts.append($0) }
        defer { sink.unregister() }

        let method = await makeService(platform, sink: sink)
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .inProcess)
        #expect(received.texts == ["hello"])
        #expect(platform.accessibilityWrites.isEmpty)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func textAimedAtAnotherAppIgnoresTheSink() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        let sink = InProcessTextSink()
        let received = Received()
        sink.register { received.texts.append($0) }
        defer { sink.unregister() }

        let method = await makeService(platform, sink: sink)
            .insert("hello", targeting: "com.app", element: nil)

        #expect(method == .clipboardPaste)
        #expect(received.texts.isEmpty)
    }

    @Test func withoutARegisteredSinkEchoNodeIsInsertedLikeAnyOtherApp() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")

        let method = await makeService(platform, sink: InProcessTextSink())
            .insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .clipboardPaste)
    }

    @Test func noReturnKeystrokeFollowsAnInProcessDelivery() async {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode")
        let sink = InProcessTextSink()
        sink.register { _ in }
        defer { sink.unregister() }

        let delivered = await makeService(platform, sink: sink)
            .deliver("hello", pressReturn: true, targeting: "com.echonode", element: nil)

        #expect(delivered)
        #expect(platform.keyPresses.isEmpty)
    }

    @Test func unregisteringStopsDelivery() {
        let sink = InProcessTextSink()
        sink.register { _ in }
        sink.unregister()

        #expect(!sink.isRegistered)
        #expect(!sink.deliver("hello"))
    }
}
