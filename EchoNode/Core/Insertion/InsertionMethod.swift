/// Which insertion strategy successfully delivered dictated text.
nonisolated enum InsertionMethod: CaseIterable {
    case accessibility
    case clipboardPaste
}

/// How a `deliver` call ended.
nonisolated enum InsertionDelivery: Equatable {
    /// The text reached its target via `method`; `nil` for an enter-only dictation.
    case delivered(via: InsertionMethod?)
    /// Handed straight to a text field in EchoNode's own window.
    case inProcess
    /// Delivery could not be verified; the text is available for a manual paste.
    case copiedToClipboard
    case failed

    var succeeded: Bool {
        switch self {
        case .delivered, .inProcess: true
        case .failed, .copiedToClipboard: false
        }
    }
}
