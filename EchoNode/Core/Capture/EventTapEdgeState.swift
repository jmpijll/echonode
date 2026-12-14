import Foundation

/// The last press state reported by a listen-only event tap, and the edges
/// that state changes produce.
///
/// `CGEventTap` delivers a press and its release as two separate events, and
/// macOS can disable a tap (`.tapDisabledByTimeout`, `.tapDisabledByUserInput`)
/// between them without redelivering what was missed. Keeping the state here
/// lets `FnKeyMonitor` and `MouseButtonMonitor` re-sync it against live input
/// when the tap is re-enabled, so a press released while the tap was off emits
/// its `.up` instead of leaving the next press read as a release (or ignored).
nonisolated struct EventTapEdgeState {
    /// Whether the watched key or button is currently reported as held.
    private(set) var isDown = false

    /// Records one reading, returning the edge only when it flips the state.
    @discardableResult
    mutating func observe(isDown: Bool) -> HotkeyEdge? {
        guard isDown != self.isDown else { return nil }
        self.isDown = isDown
        return isDown ? .down : .up
    }

    /// Re-syncs after the system re-enabled a tap that was disabled.
    ///
    /// - Parameter liveIsDown: what the source reports right now, or `nil`
    ///   when the system cannot report it. An unavailable reading treats a
    ///   press held through the outage as released, because its matching
    ///   `.up` is the event most likely to have been lost.
    @discardableResult
    mutating func reconcile(liveIsDown: Bool?) -> HotkeyEdge? {
        observe(isDown: liveIsDown ?? false)
    }

    /// Forgets the current state without reporting an edge (a stopped tap).
    mutating func reset() {
        isDown = false
    }
}
