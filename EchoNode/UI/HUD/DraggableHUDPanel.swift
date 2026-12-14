import AppKit

/// A plain `NSPanel` that also reports a double-click anywhere in its
/// background — `isMovableByWindowBackground` already handles the drag
/// itself, but AppKit has no built-in "double-click the background" signal
/// to hook into otherwise — and a right-click, for the context menu.
final class DraggableHUDPanel: NSPanel {
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onOrderFront: ((NSRect) -> Void)?
    var isPrimaryMouseButtonDown: () -> Bool = { (NSEvent.pressedMouseButtons & 1) != 0 }
    private var dragGate = HUDDragGate()

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            dragGate.beginDrag()
        case .leftMouseUp:
            dragGate.cancel()
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performDrag(with event: NSEvent) {
        dragGate.beginDrag()
        super.performDrag(with: event)
    }

    override func orderFrontRegardless() {
        onOrderFront?(frame)
        super.orderFrontRegardless()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    func beginUserDrag() {
        dragGate.beginDrag()
    }

    func cancelUserDrag() {
        dragGate.cancel()
    }

    func handleScreenChange() {
        dragGate.handleScreenChange(isPrimaryMouseButtonDown: isPrimaryMouseButtonDown())
    }

    func consumeUserDragMove() -> Bool {
        dragGate.consumeMove(isPrimaryMouseButtonDown: isPrimaryMouseButtonDown())
    }
}
