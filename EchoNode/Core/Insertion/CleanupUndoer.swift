import AppKit
import ApplicationServices

/// Where an insertion ended up: the app and field it went into, the text
/// that was inserted, and the caret offset (UTF-16) right after it. Only
/// built when the field read back exactly that way, so undo can later prove
/// nothing has moved since.
struct InsertionAnchor {
    let bundleID: String
    let element: AXUIElement
    let insertedText: String
    let caret: Int
}

/// Why an undo did not edit the field.
nonisolated enum UndoRefusal: Equatable {
    /// The insertion could not be read back, so there is nothing to compare against.
    case notVerifiable
    case appChanged
    case fieldChanged
    case textChanged
    /// The field would not take the selection or the write.
    case notEditable
}

nonisolated enum UndoResult: Equatable {
    case restored
    /// The field was left alone and the original text is on the clipboard.
    case copiedToClipboard(UndoRefusal)
}

/// Replaces text EchoNode just inserted with something else (the raw
/// transcript, for "Undo cleanup") — but only after proving the field still
/// holds exactly what was inserted, in the same app and element, with the
/// caret where insertion left it. Any doubt copies the replacement to the
/// clipboard instead; it never edits a field it cannot vouch for.
@MainActor final class CleanupUndoer {
    private let platform: any InsertionPlatform
    private let ownBundleID: String?

    init(platform: any InsertionPlatform = SystemInsertionPlatform(), ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.platform = platform
        self.ownBundleID = ownBundleID
    }

    /// Reads `element` back right after `text` was inserted into it. `nil`
    /// unless the field shows `text` ending exactly at a collapsed caret, in
    /// an app other than EchoNode.
    func anchor(afterInserting text: String, element: AXUIElement?, bundleID: String?) -> InsertionAnchor? {
        guard let element, let bundleID, bundleID != ownBundleID, !text.isEmpty,
              let snapshot = platform.fieldSnapshot(of: element),
              Self.endsWith(text, at: snapshot.selection.location, in: snapshot),
              snapshot.selection.length == 0
        else {
            return nil
        }
        return InsertionAnchor(bundleID: bundleID, element: element, insertedText: text, caret: snapshot.selection.location)
    }

    /// Swaps `anchor`'s inserted text for `replacement` in place, or copies
    /// `replacement` to the clipboard when any check fails (a `nil` anchor
    /// is the "could not read the insertion back" case).
    func replace(_ anchor: InsertionAnchor?, with replacement: String) -> UndoResult {
        guard let anchor else { return copy(replacement, because: .notVerifiable) }
        if let refusal = refusal(for: anchor) {
            return copy(replacement, because: refusal)
        }

        let inserted = NSRange(location: anchor.caret - anchor.insertedText.utf16.count, length: anchor.insertedText.utf16.count)
        guard platform.setSelection(inserted, on: anchor.element),
              platform.fieldSnapshot(of: anchor.element)
              .map({ $0.selection == inserted && Self.endsWith(anchor.insertedText, at: anchor.caret, in: $0) }) == true
        else {
            return copy(replacement, because: .notEditable, restoringCaretTo: anchor)
        }
        guard platform.setSelectedText(replacement, on: anchor.element) else {
            return copy(replacement, because: .notEditable, restoringCaretTo: anchor)
        }
        return .restored
    }

    private func refusal(for anchor: InsertionAnchor) -> UndoRefusal? {
        guard let frontmost = platform.frontmostBundleID, frontmost == anchor.bundleID, frontmost != ownBundleID else {
            return .appChanged
        }
        guard platform.isFocused(anchor.element) else { return .fieldChanged }
        guard let snapshot = platform.fieldSnapshot(of: anchor.element) else { return .notVerifiable }
        guard snapshot.selection.length == 0, snapshot.selection.location == anchor.caret,
              Self.endsWith(anchor.insertedText, at: anchor.caret, in: snapshot)
        else {
            return .textChanged
        }
        return nil
    }

    private func copy(_ text: String, because refusal: UndoRefusal, restoringCaretTo anchor: InsertionAnchor? = nil) -> UndoResult {
        if let anchor {
            _ = platform.setSelection(NSRange(location: anchor.caret, length: 0), on: anchor.element)
        }
        Log.insertion.info("Undo cleanup left the field alone: \(String(describing: refusal), privacy: .public)")
        platform.replacePasteboard(with: text)
        return .copiedToClipboard(refusal)
    }

    /// Whether `snapshot`'s text has `text` ending exactly at UTF-16 offset `end`.
    private static func endsWith(_ text: String, at end: Int, in snapshot: FieldSnapshot) -> Bool {
        let length = text.utf16.count
        let whole = snapshot.text as NSString
        guard end >= length, end <= whole.length else { return false }
        return whole.substring(with: NSRange(location: end - length, length: length)) == text
    }
}
