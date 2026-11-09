import ApplicationServices

/// Reads the text selected in the focused field, for Command Mode, Transforms
/// and Casing, which rewrite exactly that text. The security verdict comes
/// before anything else is read from the element: a password or other
/// protected field, or one that can't be classified, is never read.
@MainActor struct SelectionReader {
    enum Result: Equatable {
        case text(String)
        /// Nothing is focused or selected.
        case nothing
        /// The focused field is protected or couldn't be checked; nothing was read from it.
        case refused

        /// The selected text, if there was any.
        var text: String? {
            if case let .text(text) = self {
                text
            } else {
                nil
            }
        }
    }

    private let platform: any InsertionPlatform

    /// Preserve command/transform selection reads: a short read timeout must
    /// not make an existing selection look like the intentional "nothing selected" case.
    init(platform: any InsertionPlatform = SystemInsertionPlatform(readTimeout: nil)) {
        self.platform = platform
    }

    func read() -> Result {
        guard let element = platform.focusedElement() else { return .nothing }
        guard platform.secureVerdict(of: element).allowsReading else { return .refused }
        guard let text = platform.selectedText(of: element), !text.isEmpty else { return .nothing }
        return .text(text)
    }
}
