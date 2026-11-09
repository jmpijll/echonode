import AppKit
import ApplicationServices
@testable import EchoNode
import Testing

/// "EchoNode as a target": a dictation that starts in one of EchoNode's own
/// windows has its destination decided once, at the start
/// (`ownAppDestination`), and delivery goes there or fails.
@MainActor
struct InsertionServiceInProcessTests {
    private final class Received {
        var texts: [String] = []
    }

    private final class WindowBox {
        var key: NSWindow?
        var scratchpadIsKey = false
        var ownWindowIsKey = false
    }

    /// A sink whose field is focused in `field`; `box` stands in for the key
    /// window (a headless test run has none).
    private final class Fixture {
        let received = Received()
        let field = NSWindow()
        let settings = NSWindow()
        let sink: InProcessTextSink
        let box = WindowBox()
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.echonode", pasteboardString: "original")
        let service: InsertionService

        init(focused: Bool = true) {
            let box = box
            sink = InProcessTextSink(keyWindow: { box.key })
            service = InsertionService(
                platform: platform, inProcessSink: sink, ownBundleID: "com.echonode", scratchpadIsKey: { box.scratchpadIsKey },
                ownWindowIsKey: { box.ownWindowIsKey }
            )
            box.key = field
            let received = received
            sink.register { received.texts.append($0) }
            sink.attach(window: field)
            sink.setFieldFocused(focused)
        }

        deinit {
            MainActor.assumeIsolated { sink.unregister() }
        }

        /// What the coordinator does as recording starts.
        func startRecording(in bundleID: String? = "com.echonode") -> OwnAppDestination? {
            service.ownAppDestination(frontmostBundleID: bundleID)
        }

        func endRecording(
            _ text: String, pressReturn: Bool = true, ownApp: OwnAppDestination?, element: AXUIElement? = nil
        ) async -> InsertionDelivery {
            await service.deliver(text, pressReturn: pressReturn, targeting: "com.echonode", element: element, ownApp: ownApp)
        }

        var untouched: Bool {
            platform.keyPresses.isEmpty && platform.accessibilityWrites.isEmpty
                && platform.pasteboardChangeCount == 0 && received.texts.isEmpty
        }
    }

    private func isSink(_ destination: OwnAppDestination?) -> Bool {
        if case .sink = destination {
            return true
        }
        return false
    }

    private func isRefused(_ destination: OwnAppDestination?) -> Bool {
        if case .refused = destination {
            return true
        }
        return false
    }

    // MARK: Deciding at the start

    @Test func startingInTheAcceptingTryItFieldTargetsTheSink() {
        #expect(isSink(Fixture().startRecording()))
    }

    @Test func startingInAnyOtherEchoNodeWindowIsRefused() {
        let inSettings = Fixture()
        inSettings.box.key = inSettings.settings
        #expect(isRefused(inSettings.startRecording()))

        #expect(isRefused(Fixture(focused: false).startRecording()))
    }

    @Test func startingInAnotherAppOrTheScratchpadIsNotAnEchoNodeTarget() {
        let fixture = Fixture()
        #expect(fixture.startRecording(in: "com.app") == nil)
        #expect(fixture.startRecording(in: nil) == nil)

        fixture.box.scratchpadIsKey = true
        #expect(fixture.startRecording() == nil)
    }

    @Test func anAccessoryKeyWindowUsesTheSinkEvenWhenWorkspaceReportsAnotherApp() async {
        let fixture = Fixture()
        fixture.box.ownWindowIsKey = true
        let destination = fixture.startRecording(in: "com.app")
        #expect(isSink(destination))
        let delivery = await fixture.endRecording("hello", ownApp: destination)
        #expect(delivery == .inProcess)
        #expect(fixture.received.texts == ["hello"])
        #expect(fixture.platform.accessibilityWrites.isEmpty)
        #expect(fixture.platform.keyPresses.isEmpty)
    }

    @Test func anAccessorySettingsWindowCannotFallThroughToPaste() async {
        let fixture = Fixture()
        fixture.box.ownWindowIsKey = true
        fixture.box.key = fixture.settings
        #expect(isRefused(fixture.startRecording(in: "com.app")))
        let delivery = await fixture.endRecording("private", ownApp: nil)
        #expect(delivery == .failed)
        #expect(fixture.platform.keyPresses.isEmpty)
        #expect(fixture.platform.pasteboardString == "original")
    }

    // MARK: Delivering what was decided

    @Test func tryItThenSettingsStillReachesTheFieldWithoutPasteOrReturn() async {
        let fixture = Fixture()
        let destination = fixture.startRecording()
        fixture.box.key = fixture.settings

        let delivered = await fixture.endRecording("hello", ownApp: destination)

        #expect(delivered == .inProcess)
        #expect(delivered.hudFlash == nil, "a Try-it delivery is neither a paste nor a failure")
        #expect(fixture.received.texts == ["hello"])
        #expect(fixture.platform.keyPresses.isEmpty)
        #expect(fixture.platform.accessibilityWrites.isEmpty)
    }

    @Test func anEnterOnlyDictationIntoTheTryItFieldHasNothingToInsertAndNoReturn() async {
        let fixture = Fixture()
        let destination = fixture.startRecording()

        let delivered = await fixture.endRecording("", ownApp: destination)

        #expect(delivered == .delivered(via: nil))
        #expect(fixture.untouched)
    }

    @Test func tryItThenClosingOnboardingFailsWithoutAnyKeystroke() async {
        let fixture = Fixture()
        let destination = fixture.startRecording()
        fixture.sink.unregister()

        let delivered = await fixture.endRecording("hello", ownApp: destination)

        #expect(delivered == .failed)
        #expect(delivered.hudFlash == .insertionFailed)
        #expect(fixture.untouched)
        #expect(fixture.platform.pasteboardString == "original")
    }

    @Test func aTargetFromAnEarlierRegistrationDoesNotReachANewOne() async {
        let fixture = Fixture()
        let stale = fixture.startRecording()
        fixture.sink.unregister()
        let received = fixture.received
        fixture.sink.register { received.texts.append($0) }

        let delivered = await fixture.endRecording("hello", ownApp: stale)

        #expect(!delivered.succeeded)
        #expect(fixture.untouched)
    }

    @Test func settingsThenTryItDeliversNothing() async {
        let fixture = Fixture()
        fixture.box.key = fixture.settings
        let destination = fixture.startRecording()
        fixture.box.key = fixture.field

        let delivered = await fixture.endRecording("hello", ownApp: destination, element: AXUIElementCreateSystemWide())

        #expect(!delivered.succeeded)
        #expect(fixture.untouched)
    }

    @Test func anEnterOnlyDictationNeverSynthesizesReturnInEchoNode() async {
        let fixture = Fixture()
        let tryIt = fixture.startRecording()
        #expect(await fixture.endRecording("", ownApp: tryIt).succeeded)
        fixture.box.key = fixture.settings
        #expect(await !fixture.endRecording("", ownApp: fixture.startRecording()).succeeded)

        #expect(fixture.platform.keyPresses.isEmpty)
    }

    // MARK: Everything else is unchanged

    @Test func aDictationThatStartedInAnotherAppKeepsItsAccessibilityTarget() async {
        let fixture = Fixture()
        fixture.platform.frontmostBundleID = "com.app"
        let destination = fixture.startRecording(in: "com.app")

        let delivered = await fixture.service.deliver(
            "hello", pressReturn: false, targeting: "com.app", element: AXUIElementCreateSystemWide(), ownApp: destination
        )

        #expect(destination == nil)
        #expect(delivered.succeeded)
        #expect(fixture.platform.accessibilityWrites == ["hello"])
        #expect(fixture.received.texts.isEmpty)
    }

    /// Started in another app, switched into an EchoNode window before the
    /// recording ended: the captured target is EchoNode, which is never pasted into.
    @Test func switchingIntoEchoNodeAtTheEndNeverPastesOrPressesReturn() async {
        let fixture = Fixture()

        let delivered = await fixture.endRecording("hello", ownApp: nil)

        #expect(!delivered.succeeded)
        #expect(fixture.untouched)
    }

    // MARK: Return obeys the same guard as the paste

    @Test func anEnterOnlyDictationThatEndsInTryItSendsNoReturn() async {
        let fixture = Fixture()

        _ = await fixture.endRecording("", ownApp: nil)

        #expect(fixture.platform.keyPresses.isEmpty)
    }

    @Test func anEnterOnlyDictationFromTheScratchpadSendsNoReturnOnceSettingsIsInFront() async {
        let fixture = Fixture()
        fixture.box.scratchpadIsKey = true
        let destination = fixture.startRecording()
        fixture.box.scratchpadIsKey = false
        fixture.box.key = fixture.settings

        _ = await fixture.endRecording("", ownApp: destination)

        #expect(destination == nil)
        #expect(fixture.platform.keyPresses.isEmpty)
    }

    @Test func switchingFromTheScratchpadToSettingsDuringThePasteDelaySendsNoReturn() async {
        let fixture = Fixture()
        fixture.box.scratchpadIsKey = true
        let box = fixture.box
        fixture.platform.onSleep = { box.scratchpadIsKey = false }

        let delivered = await fixture.endRecording("hello", ownApp: nil)

        #expect(delivered.succeeded)
        #expect(fixture.platform.keyPresses == [KeyCodes.vKey])
    }

    @Test func theScratchpadStillReceivesPasteAndReturn() async {
        let fixture = Fixture()
        fixture.box.scratchpadIsKey = true

        let delivered = await fixture.endRecording("hello", ownApp: nil)

        #expect(delivered.succeeded)
        #expect(fixture.platform.keyPresses == [KeyCodes.vKey, KeyCodes.returnKey])
    }

    @Test func theScratchpadStillReceivesPastedText() async {
        let fixture = Fixture()
        fixture.box.scratchpadIsKey = true

        let method = await fixture.service.insert("hello", targeting: "com.echonode", element: nil)

        #expect(method == .delivered(via: .clipboardPaste))
    }
}
