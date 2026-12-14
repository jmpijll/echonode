@testable import EchoNode
import Testing

/// The pure edge tracker behind both event-tap monitors: a press and its
/// release, a tap disabled in between, and the re-enable that follows.
struct EventTapEdgeStateTests {
    @Test func aPressAndItsReleaseReportBothEdges() {
        var state = EventTapEdgeState()

        #expect(state.observe(isDown: true) == .down)
        #expect(state.isDown)
        #expect(state.observe(isDown: false) == .up)
        #expect(!state.isDown)
    }

    @Test func aRepeatedReadingReportsNoEdge() {
        var state = EventTapEdgeState()

        #expect(state.observe(isDown: false) == nil)
        _ = state.observe(isDown: true)
        #expect(state.observe(isDown: true) == nil)
    }

    @Test func reEnablingWhileIdleAndStillUpReportsNothing() {
        var state = EventTapEdgeState()

        #expect(state.reconcileAfterReenable(isCurrentlyDown: false) == nil)
        #expect(!state.isDown)
        #expect(!state.suppressesPress)
    }

    @Test func aPressThatStartedWhileDisabledIsIgnoredUntilReleased() {
        var state = EventTapEdgeState()

        // Recovery never invents a press, even though Fn (or the button) is
        // physically down right now.
        #expect(state.reconcileAfterReenable(isCurrentlyDown: true) == nil)
        #expect(!state.isDown)
        #expect(state.suppressesPress)

        // The same hold's further readings stay silent, and its release is
        // swallowed rather than reported as this monitor's own.
        #expect(state.observe(isDown: true) == nil)
        #expect(state.observe(isDown: false) == nil)
        #expect(!state.suppressesPress)

        // The next fresh press works normally.
        #expect(state.observe(isDown: true) == .down)
        #expect(state.isDown)
    }

    @Test func anUnknownLiveReadingWhileIdleLeavesTheMonitorIdle() {
        var state = EventTapEdgeState()

        #expect(state.reconcileAfterReenable(isCurrentlyDown: nil) == nil)
        #expect(!state.isDown)
        #expect(!state.suppressesPress)
    }

    @Test func aReleaseMissedWhileTheTapWasDisabledReportsUp() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcileAfterReenable(isCurrentlyDown: false) == .up)
        #expect(!state.isDown)
    }

    @Test func aPressStillHeldThroughTheOutageStaysDown() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcileAfterReenable(isCurrentlyDown: true) == nil)
        #expect(state.isDown)
    }

    @Test func anUnavailableLiveReadingReleasesAHeldPress() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcileAfterReenable(isCurrentlyDown: nil) == .up)
        #expect(!state.isDown)
    }

    @Test func resetForgetsAHeldPressAndSuppressionWithoutReportingAnEdge() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        state.reset()

        #expect(!state.isDown)
        #expect(!state.suppressesPress)
        #expect(state.observe(isDown: false) == nil)
    }

    @Test func recoveryWhileIdleNeverProducesADictationIntentInAnyMode() {
        for mode in HotkeyMode.allCases {
            var state = EventTapEdgeState()
            let edge = state.reconcileAfterReenable(isCurrentlyDown: true)
            #expect(edge == nil)
            for isDictating in [false, true] {
                #expect(intent(for: edge, mode: mode, isDictating: isDictating) == nil)
            }
        }
    }

    @Test func aReleaseRecoveredWhileDictatingStillEndsPushToTalk() throws {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)
        let recovered = state.reconcileAfterReenable(isCurrentlyDown: false)
        let edge = try #require(recovered)

        #expect(HotkeyIntentMapper.intent(for: edge, mode: .pushToTalk, isDictating: true) == .end)
    }

    private func intent(for edge: HotkeyEdge?, mode: HotkeyMode, isDictating: Bool) -> DictationIntent? {
        guard let edge else { return nil }
        return HotkeyIntentMapper.intent(for: edge, mode: mode, isDictating: isDictating)
    }
}

/// Both monitors' use of the tracker, driven without Accessibility grants or
/// real `CGEvent`s.
@MainActor
struct EventTapMonitorReconciliationTests {
    @Test func fnReportsNormalEdgesAndIgnoresRepeats() {
        let monitor = FnKeyMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }

        monitor.applyFnState(isDown: true)
        monitor.applyFnState(isDown: true)
        monitor.applyFnState(isDown: false)

        #expect(edges == [.down, .up])
    }

    @Test func anFnReleaseMissedWhileDisabledEndsTheHoldOnReEnable() {
        let monitor = FnKeyMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyFnState(isDown: true)
        monitor.currentFnIsDown = { false }

        monitor.reconcileEdgeState()

        #expect(edges == [.down, .up])
    }

    @Test func aKeptFnHoldSurvivesTheReEnableWithoutAnEdge() {
        let monitor = FnKeyMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyFnState(isDown: true)
        monitor.currentFnIsDown = { true }

        monitor.reconcileEdgeState()

        #expect(edges == [.down])
    }

    @Test func anFnPressMissedWhileDisabledIsIgnoredUntilReleased() {
        let monitor = FnKeyMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.currentFnIsDown = { true }

        monitor.reconcileEdgeState()
        monitor.applyFnState(isDown: true)
        monitor.applyFnState(isDown: false)
        monitor.applyFnState(isDown: true)

        #expect(edges == [.down])
    }

    @Test func mouseReportsNormalEdgesForTheWatchedButton() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }

        monitor.applyButtonState(isDown: true)
        monitor.applyButtonState(isDown: true)
        monitor.applyButtonState(isDown: false)

        #expect(edges == [.down, .up])
    }

    @Test func theProductionMouseRecoveryReleasesAHeldExtraButton() {
        // Extra buttons (3–8) have no readable live state; recovery must force
        // a release instead of guessing from `CGEventSource`.
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyButtonState(isDown: true)

        monitor.reconcileEdgeState()

        #expect(edges == [.down, .up])
    }

    @Test func theProductionMouseRecoveryLeavesAnIdleMonitorIdle() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }

        monitor.reconcileEdgeState()

        #expect(edges.isEmpty)
    }

    @Test func aKeptMouseHoldSurvivesWhenLiveStateIsReadable() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyButtonState(isDown: true)
        monitor.liveStateReader = { _ in true }

        monitor.reconcileEdgeState()

        #expect(edges == [.down])
    }

    @Test func changingTheWatchedButtonEndsAHeldPress() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyButtonState(isDown: true)

        monitor.buttonNumber = 4

        #expect(edges == [.down, .up])
        // A release for the old button now reports nothing at all.
        monitor.applyButtonState(isDown: false)
        #expect(edges == [.down, .up])
    }

    @Test func stoppingWhileHeldReportsTheReleaseAndTheNextPressIsFresh() {
        let fnMonitor = FnKeyMonitor()
        var fnEdges: [HotkeyEdge] = []
        fnMonitor.onEdge = { fnEdges.append($0) }
        fnMonitor.applyFnState(isDown: true)
        fnMonitor.stop()
        fnMonitor.applyFnState(isDown: false)
        fnMonitor.applyFnState(isDown: true)
        #expect(fnEdges == [.down, .up, .down])

        let mouseMonitor = MouseButtonMonitor()
        var mouseEdges: [HotkeyEdge] = []
        mouseMonitor.onEdge = { mouseEdges.append($0) }
        mouseMonitor.applyButtonState(isDown: true)
        mouseMonitor.stop()
        mouseMonitor.buttonNumber = 4
        mouseMonitor.applyButtonState(isDown: false)
        mouseMonitor.applyButtonState(isDown: true)
        #expect(mouseEdges == [.down, .up, .down])
    }
}
