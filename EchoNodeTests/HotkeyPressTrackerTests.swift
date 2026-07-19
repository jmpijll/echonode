@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HotkeyPressTrackerTests {
    @Test func returnsZeroOnDown() {
        let tracker = HotkeyPressTracker(now: { 100 })
        #expect(tracker.heldDuration(for: .fnKey, edge: .down) == 0)
    }

    @Test func returnsElapsedTimeOnUp() {
        var currentTime: TimeInterval = 100
        let tracker = HotkeyPressTracker(now: { currentTime })

        _ = tracker.heldDuration(for: .fnKey, edge: .down)
        currentTime = 100.75
        #expect(tracker.heldDuration(for: .fnKey, edge: .up) == 0.75)
    }

    @Test func returnsZeroOnStrayUpWithNoMatchingDown() {
        let tracker = HotkeyPressTracker(now: { 100 })
        #expect(tracker.heldDuration(for: .mouseButton, edge: .up) == 0)
    }

    @Test func tracksSourcesIndependently() {
        var currentTime: TimeInterval = 0
        let tracker = HotkeyPressTracker(now: { currentTime })

        _ = tracker.heldDuration(for: .fnKey, edge: .down)
        currentTime = 1
        _ = tracker.heldDuration(for: .keyboardShortcut, edge: .down)
        currentTime = 2

        #expect(tracker.heldDuration(for: .fnKey, edge: .up) == 2)
        #expect(tracker.heldDuration(for: .keyboardShortcut, edge: .up) == 1)
    }
}
