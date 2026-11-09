import AppKit
import ApplicationServices

/// Where an insertion ended up: the app and field it went into, the text
/// that was inserted, and the whole field (value and selection) as read back
/// right after it. Only built when that read-back is exactly the field as it
/// was before, with the inserted text added at the caret, so undo can later
/// prove nothing at all has changed since.
struct InsertionAnchor {
    let bundleID: String
    let element: AXUIElement
    let insertedText: String
    let field: FieldSnapshot

    /// UTF-16 offset right after the inserted text.
    var caret: Int {
        field.selection.location
    }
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
/// transcript, for "Undo cleanup") — but only after proving the field is still
/// exactly as the insertion left it, in the same app and element. Any doubt
/// copies the replacement to the clipboard instead; it never edits a field it
/// cannot vouch for.
@MainActor final class CleanupUndoer {
    private let platform: any InsertionPlatform
    private let ownBundleID: String?
    private let ownProcessID: pid_t

    init(
        platform: any InsertionPlatform = SystemInsertionPlatform(),
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.platform = platform
        self.ownBundleID = ownBundleID
        self.ownProcessID = ownProcessID
    }

    /// Whether `element` provably belongs to another app. EchoNode's own
    /// windows are never read or edited, whatever app is reported frontmost.
    private func belongsToAnotherApp(_ element: AXUIElement) -> Bool {
        platform.owningProcessID(of: element).map { $0 != ownProcessID } ?? false
    }

    /// `element`'s text and selection, read just before inserting so
    /// `anchor` can tell what the insertion changed.
    func snapshot(of element: AXUIElement?) -> FieldSnapshot? {
        guard let element, belongsToAnotherApp(element), platform.secureVerdict(of: element).allowsReading else { return nil }
        return platform.fieldSnapshot(of: element).flatMap { $0.hasValidSelection ? $0 : nil }
    }

    /// Reads `element` back right after `text` was inserted into it. `nil`
    /// unless `element` is focused in an app other than EchoNode and now holds
    /// exactly `before` with `text` replacing its selection and the caret
    /// right after it. That comparison is also what proves a paste landed in
    /// this field and not in another one, which is why the text must actually
    /// have changed: a field that reads the same before and after proves
    /// nothing, whatever it holds.
    func anchor(afterInserting text: String, element: AXUIElement?, bundleID: String?, before: FieldSnapshot?) -> InsertionAnchor? {
        guard let element, let bundleID, bundleID != ownBundleID, !text.isEmpty, let before, before.hasValidSelection,
              belongsToAnotherApp(element), platform.isFocused(element), platform.secureVerdict(of: element).allowsReading,
              let after = platform.fieldSnapshot(of: element), after.hasValidSelection,
              !after.text.utf16.elementsEqual(before.text.utf16)
        else {
            return nil
        }
        let expected = FieldSnapshot(
            text: (before.text as NSString).replacingCharacters(in: before.selection, with: text),
            selection: NSRange(location: before.selection.location + text.utf16.count, length: 0)
        )
        guard after == expected else { return nil }
        return InsertionAnchor(bundleID: bundleID, element: element, insertedText: text, field: after)
    }

    /// Swaps `anchor`'s inserted text for `replacement` in place, or copies
    /// `replacement` to the clipboard when any check fails (a `nil` anchor
    /// is the "could not read the insertion back" case).
    func replace(_ anchor: InsertionAnchor?, with replacement: String) -> UndoResult {
        guard let anchor else { return copy(replacement, because: .notVerifiable) }
        if let refusal = refusal(for: anchor) {
            return copy(replacement, because: refusal)
        }

        let length = anchor.insertedText.utf16.count
        let inserted = NSRange(location: anchor.caret - length, length: length)
        let selected = FieldSnapshot(text: anchor.field.text, selection: inserted)
        guard platform.setSelection(inserted, on: anchor.element), platform.fieldSnapshot(of: anchor.element) == selected else {
            return copy(replacement, because: .notEditable, restoringCaretTo: anchor)
        }
        // Moving the selection takes a moment; focus may have gone elsewhere
        // meanwhile, and the write would then land in the field left behind.
        // Nothing is restored in that case: the selection is not ours to touch
        // once the field has lost focus.
        if let refusal = focusRefusal(for: anchor) {
            return copy(replacement, because: refusal)
        }
        let write = platform.setSelectedText(replacement, on: anchor.element)
        if write == .uncertain {
            return copy(replacement, because: .notEditable)
        }
        guard write == .inserted else {
            return copy(replacement, because: .notEditable, restoringCaretTo: anchor)
        }
        return .restored
    }

    private func refusal(for anchor: InsertionAnchor) -> UndoRefusal? {
        if let refusal = focusRefusal(for: anchor) {
            return refusal
        }
        guard platform.secureVerdict(of: anchor.element).allowsReading,
              let snapshot = platform.fieldSnapshot(of: anchor.element)
        else {
            return .notVerifiable
        }
        return snapshot == anchor.field ? nil : .textChanged
    }

    private func focusRefusal(for anchor: InsertionAnchor) -> UndoRefusal? {
        guard let frontmost = platform.frontmostBundleID, frontmost == anchor.bundleID, frontmost != ownBundleID else {
            return .appChanged
        }
        guard belongsToAnotherApp(anchor.element) else { return .appChanged }
        return platform.isFocused(anchor.element) ? nil : .fieldChanged
    }

    private func copy(_ text: String, because refusal: UndoRefusal, restoringCaretTo anchor: InsertionAnchor? = nil) -> UndoResult {
        if let anchor, focusRefusal(for: anchor) == nil {
            _ = platform.setSelection(NSRange(location: anchor.caret, length: 0), on: anchor.element)
        }
        Log.insertion.info("Undo cleanup left the field alone: \(String(describing: refusal), privacy: .public)")
        platform.replacePasteboard(with: text)
        return .copiedToClipboard(refusal)
    }
}
