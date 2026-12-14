import Foundation

/// The last press state reported by a listen-only event tap, and the edges
/// that state changes produce.
///
/// `CGEventTap` delivers a press and its release as two separate events, and
/// macOS can disable a tap (`.tapDisabledByTimeout`, `.tapDisabledByUserInput`)
/// between them without redelivering what was missed. Keeping the state here
/// lets `FnKeyMonitor` and `MouseButtonMonitor` re-sync it when the tap is
/// re-enabled, so a press released while the tap was off emits its `.up`
/// instead of leaving the next press read as a release (or ignored).
nonisolated struct EventTapEdgeState {
    /// Whether a press is currently being reported as held.
    private(set) var isDown = false
    /// True when a press began while the tap was disabled and was therefore
    /// never reported: its release is swallowed so the next press starts clean.
    private(set) var suppressesPress = false

    /// Records one reading, returning the edge only when it flips the state.
    @discardableResult
    mutating func observe(isDown: Bool) -> HotkeyEdge? {
        guard !isDown else {
            // Part of the hold that started while the tap was off: ignored
            // until that hold is released.
            guard !suppressesPress, !self.isDown else { return nil }
            self.isDown = true
            return .down
        }
        suppressesPress = false
        guard self.isDown else { return nil }
        self.isDown = false
        return .up
    }

    /// Re-syncs after the system re-enabled a tap that was disabled.
    ///
    /// Recovery is release-only: it can end a press the tap was still tracking
    /// when it went off, but it never invents a press. A hold that started
    /// while the tap was off is swallowed until it is released, so recovery
    /// can never start or stop a recording from a stale snapshot; the next
    /// fresh press is read normally.
    ///
    /// - Parameter isCurrentlyDown: the source's live reading, or `nil` when it
    ///   cannot be read. A held press ends on `false` or an unknown reading.
    @discardableResult
    mutating func reconcileAfterReenable(isCurrentlyDown: Bool?) -> HotkeyEdge? {
        if isDown {
            guard isCurrentlyDown != true else { return nil }
            isDown = false
            return .up
        }
        suppressesPress = isCurrentlyDown == true
        return nil
    }

    /// Forgets the current state without reporting an edge.
    mutating func reset() {
        isDown = false
        suppressesPress = false
    }
}
