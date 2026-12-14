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

        #expect(state.reconcile(liveIsDown: false) == nil)
        #expect(!state.isDown)
    }

    @Test func aPressMissedWhileTheTapWasDisabledReportsDown() {
        var state = EventTapEdgeState()

        #expect(state.reconcile(liveIsDown: true) == .down)
        #expect(state.isDown)
    }

    @Test func aReleaseMissedWhileTheTapWasDisabledReportsUp() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcile(liveIsDown: false) == .up)
        #expect(!state.isDown)
    }

    @Test func aPressStillHeldThroughTheOutageStaysDown() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcile(liveIsDown: true) == nil)
        #expect(state.isDown)
    }

    @Test func anUnavailableLiveReadingReleasesAHeldPress() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        #expect(state.reconcile(liveIsDown: nil) == .up)
        #expect(!state.isDown)
    }

    @Test func resetForgetsAHeldPressWithoutReportingAnEdge() {
        var state = EventTapEdgeState()
        _ = state.observe(isDown: true)

        state.reset()

        #expect(!state.isDown)
        #expect(state.observe(isDown: false) == nil)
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

    @Test func anFnPressMissedWhileDisabledReportsDownOnReEnable() {
        let monitor = FnKeyMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.currentFnIsDown = { true }

        monitor.reconcileEdgeState()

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

    @Test func aMouseReleaseMissedWhileDisabledEndsTheHoldOnReEnable() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyButtonState(isDown: true)
        monitor.currentButtonIsDown = { _ in nil }

        monitor.reconcileEdgeState()

        #expect(edges == [.down, .up])
    }

    @Test func aKeptMouseHoldSurvivesTheReEnableWithoutAnEdge() {
        let monitor = MouseButtonMonitor()
        var edges: [HotkeyEdge] = []
        monitor.onEdge = { edges.append($0) }
        monitor.applyButtonState(isDown: true)
        monitor.currentButtonIsDown = { _ in true }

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
}
