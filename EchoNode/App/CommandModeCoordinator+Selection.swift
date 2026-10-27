/// The menu-triggered rewrites' (Transforms, Casing) way into the selection.
extension CommandModeCoordinator {
    /// The selected text for a menu-triggered rewrite, or `nil` after saying
    /// why there is none: nothing selected, or a protected field that was not read.
    func selectionForMenuAction() -> String? {
        switch selectionReader.read() {
        case let .text(selection):
            return selection
        case .nothing:
            setOutcome(.nothingSelected)
        case .refused:
            setOutcome(.protectedField)
            hud.flash(.protectedFieldNotRead)
        }
        return nil
    }
}
