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
    case failed

    /// The delivery for a bare `insert` result, where `nil` means it failed.
    init(insertedVia method: InsertionMethod?) {
        self = method.map { .delivered(via: $0) } ?? .failed
    }

    var succeeded: Bool {
        self != .failed
    }
}
