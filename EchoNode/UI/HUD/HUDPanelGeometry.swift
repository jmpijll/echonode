import Foundation

/// Pure positioning and clamping math for the floating HUD panel.
nonisolated enum HUDPanelGeometry {
    static let bottomMargin: CGFloat = 24

    static func defaultOrigin(in visibleFrame: NSRect, size: CGSize) -> NSPoint {
        NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.minY + bottomMargin)
    }

    static func frame(for size: CGSize, in visibleFrame: NSRect, offset: CGPoint) -> NSRect {
        let origin = defaultOrigin(in: visibleFrame, size: size)
        let offsetOrigin = NSPoint(x: origin.x + offset.x, y: origin.y + offset.y)
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - size.width)
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - size.height)
        let clampedOrigin = NSPoint(
            x: min(max(offsetOrigin.x, visibleFrame.minX), maxX),
            y: min(max(offsetOrigin.y, visibleFrame.minY), maxY)
        )
        return NSRect(origin: clampedOrigin, size: size)
    }

    static func offset(for origin: NSPoint, size: CGSize, in visibleFrame: NSRect) -> CGPoint {
        let defaultOrigin = defaultOrigin(in: visibleFrame, size: size)
        return CGPoint(x: origin.x - defaultOrigin.x, y: origin.y - defaultOrigin.y)
    }
}

/// Tracks whether an incoming `windowDidMove` belongs to a user-initiated drag
/// rather than a programmatic reposition or an AppKit display relocation.
///
/// `NSWindow.performDrag(with:)` hands off to Window Server and returns
/// immediately, so move notifications can arrive after `performDrag` returns —
/// including one final move right as the primary mouse button releases. Plain
/// clicks never arm the gate; only a drag initiation (`performDrag`,
/// `.leftMouseDragged`, or `windowWillMove` while the primary button is held)
/// does.
nonisolated struct HUDDragGate {
    private(set) var isAwaitingUserDrag = false

    mutating func beginDrag() {
        isAwaitingUserDrag = true
    }

    mutating func cancel() {
        isAwaitingUserDrag = false
    }

    /// Evaluates a `windowDidMove` notification when not programmatically
    /// positioning. Returns `true` if the move should persist the drag offset.
    ///
    /// When the primary mouse button is no longer held, the final post-release
    /// move is accepted once and the gate immediately disarms so any later
    /// system relocation is ignored.
    mutating func consumeMove(isPrimaryMouseButtonDown: Bool) -> Bool {
        guard isAwaitingUserDrag else { return false }
        if !isPrimaryMouseButtonDown {
            isAwaitingUserDrag = false
        }
        return true
    }

    /// Disarms when the window changes screens without the user holding the
    /// primary mouse button (e.g. a display disconnect or mirror toggle).
    mutating func handleScreenChange(isPrimaryMouseButtonDown: Bool) {
        if !isPrimaryMouseButtonDown {
            isAwaitingUserDrag = false
        }
    }
}
