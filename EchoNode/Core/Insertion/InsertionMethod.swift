/// Which insertion strategy successfully delivered dictated text.
nonisolated enum InsertionMethod: CaseIterable {
    case accessibility
    case clipboardPaste
    /// Handed straight to a text field in EchoNode's own window (`InProcessTextSink`).
    case inProcess
}
