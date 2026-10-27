import ApplicationServices
import Foundation

/// Reads the text already in the focused field, as context so AI polish can
/// continue a sentence naturally. The only reader of field text that runs on
/// every dictation, so it is strict about what it touches:
/// - only when the polish step will use the text (`contextForPolish`);
/// - only the system-wide focused element, never a password field and never
///   an element EchoNode itself owns (judged by process, not bundle ID);
/// - the secure check comes before any attribute is read from the element, and
///   only the value is read, truncated to the last `maxLength` characters.
@MainActor struct FieldContextReader {
    static let maxLength = 2000

    private let platform: any InsertionPlatform
    private let ownProcessID: pid_t

    init(
        platform: any InsertionPlatform = SystemInsertionPlatform(),
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.platform = platform
        self.ownProcessID = ownProcessID
    }

    /// The field's text for a polish at `intensity`, or `nil` without touching
    /// the field when that polish would not use it.
    func contextForPolish(intensity: CleanupIntensity, polishIsAvailable: Bool) -> String? {
        guard PolishPromptBuilder.consumesContext(isAvailable: polishIsAvailable, intensity: intensity) else { return nil }
        return currentText()
    }

    private func currentText() -> String? {
        guard let element = platform.focusedElement(),
              platform.owningProcessID(of: element).map({ $0 != ownProcessID }) == true,
              !platform.isSecureField(element),
              let text = platform.fieldText(of: element), !text.isEmpty
        else {
            return nil
        }
        return String(text.suffix(Self.maxLength))
    }
}
