import ApplicationServices
import Foundation

/// A field pinned for a polish attempt: the element, its app and owning
/// process. Recording previews and final insertion pin independently.
struct PinnedField {
    let element: AXUIElement
    let bundleID: String
    let processID: pid_t
}

/// Reads the text already in the field a dictation is going into, as context so
/// AI polish can continue a sentence naturally. It runs on every dictation, so
/// it is strict about what it touches:
/// - final polish pins at release; eligible recording work also pins after
///   capture starts (`pin` reads no content). Just before polish it must be the same
///   field, still focused, in the same app and process, or nothing is read:
///   polish then runs without context, and never with whatever is focused now;
/// - never a password field, and never one whose role can't be told
///   (`SecureVerdict`), never an element EchoNode itself owns (judged by
///   process, not bundle ID);
/// - the security verdict comes before any text is read, and only the value is
///   read, truncated to the last `maxLength` characters.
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

    /// Pins the field of `destination`, or `nil` when there is none worth
    /// reading (no element, EchoNode's own, an unknown owner). Reads no text.
    func pin(_ destination: InsertionDestination) -> PinnedField? {
        guard destination.ownApp == nil, let element = destination.element, let bundleID = destination.bundleID,
              let processID = platform.owningProcessID(of: element), processID != ownProcessID
        else {
            return nil
        }
        return PinnedField(element: element, bundleID: bundleID, processID: processID)
    }

    /// The pinned field's text, if it is still the focused field of the same
    /// app and process and is provably not a password field.
    func contextForPolish(in field: PinnedField?) -> String? {
        guard let field,
              platform.frontmostBundleID == field.bundleID,
              platform.isFocused(field.element),
              platform.owningProcessID(of: field.element) == field.processID,
              platform.secureVerdict(of: field.element).allowsReading,
              let text = platform.fieldText(of: field.element), !text.isEmpty
        else {
            return nil
        }
        return String(text.suffix(Self.maxLength))
    }
}
