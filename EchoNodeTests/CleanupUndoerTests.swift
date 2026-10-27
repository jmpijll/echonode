import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

@MainActor
struct CleanupUndoerTests {
    private static let bundleID = "com.app"
    private let element = AXUIElementCreateSystemWide()

    /// A field holding `text` with the caret at `caret` (UTF-16), in `com.app`.
    private func platform(_ text: String, caret: Int? = nil) -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: Self.bundleID, pasteboardString: "clipboard")
        platform.field = FieldSnapshot(text: text, selection: NSRange(location: caret ?? text.utf16.count, length: 0))
        return platform
    }

    private func undoer(_ platform: FakeInsertionPlatform) -> CleanupUndoer {
        CleanupUndoer(platform: platform, ownBundleID: "com.echonode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
    }

    /// Reads the field, inserts `text` into it the way an Accessibility write
    /// does, and anchors the result.
    private func insert(_ text: String, into platform: FakeInsertionPlatform, using undoer: CleanupUndoer) -> InsertionAnchor? {
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText(text, on: element)
        return undoer.anchor(afterInserting: text, element: element, bundleID: Self.bundleID, before: before)
    }

    // MARK: - Anchoring

    @Test func anchorsWhenTheFieldGainedExactlyTheInsertedTextAtTheCaret() {
        let platform = platform("Hi. ")
        let anchor = insert("Hello world.", into: platform, using: undoer(platform))
        #expect(anchor?.caret == "Hi. Hello world.".utf16.count)
        #expect(anchor?.field.text == "Hi. Hello world.")
    }

    @Test func doesNotAnchorWithoutAnElementOrAnApp() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)

        #expect(undoer.anchor(afterInserting: "Hello", element: nil, bundleID: Self.bundleID, before: before) == nil)
        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: nil, before: before) == nil)
    }

    @Test func doesNotAnchorWithoutAFieldReadBeforeInserting() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        _ = platform.setSelectedText("Hello", on: element)

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: nil) == nil)
    }

    @Test func doesNotAnchorInEchoNodeItself() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: "com.echonode", before: before) == nil)
    }

    @Test func doesNotAnchorWhenTheAppRewroteWhatWasInserted() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.field = FieldSnapshot(text: "Hi. HELLO", selection: NSRange(location: 9, length: 0))

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: before) == nil)
    }

    @Test func doesNotAnchorWhenTheFieldCannotBeReadBack() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.field = nil

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: before) == nil)
    }

    @Test func doesNotAnchorAFieldThatIsNotFocused() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.focusedElementMatches = false

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: before) == nil)
    }

    /// A paste goes wherever OS focus is. When it lands in another field the
    /// pinned one is untouched, and its older matching text must not be taken
    /// for the insertion.
    @Test func doesNotAnchorWhenThePinnedFieldDidNotChange() {
        let platform = platform("Hi. Hello world.")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        // The paste went to a different field, so this one stays as it was.

        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID, before: before)

        #expect(anchor == nil)
        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    /// Field A has the same words selected that the dictation holds. A paste
    /// that lands in field B leaves A's text alone, and clicking at the end of A
    /// collapses the selection: A then looks like "text + collapsed caret" even
    /// though nothing was inserted. With no change to the text there is no proof.
    @Test func doesNotAnchorWhenTheSelectedTextAlreadyEqualedTheInsertion() {
        let platform = platform("Hello world.")
        platform.field = FieldSnapshot(text: "Hello world.", selection: NSRange(location: 0, length: 12))
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        // The paste goes to another field; the user clicks back at the end of this one.
        platform.field = FieldSnapshot(text: "Hello world.", selection: NSRange(location: 12, length: 0))

        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID, before: before)

        #expect(anchor == nil)
        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))
        #expect(platform.field?.text == "Hello world.")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    @Test func doesNotAnchorWhenSomethingElseChangedTheFieldToo() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.field = FieldSnapshot(text: "Hey. Hello", selection: NSRange(location: 10, length: 0))

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: before) == nil)
    }

    @Test func anchorsAReplacedSelection() {
        let platform = platform("Say old text now")
        platform.field = FieldSnapshot(text: "Say old text now", selection: NSRange(location: 4, length: 8))
        let anchor = insert("new", into: platform, using: undoer(platform))

        #expect(anchor?.field.text == "Say new now")
        #expect(anchor?.caret == 7)
    }

    // MARK: - Ranges from Accessibility

    private nonisolated static let impossibleRanges = [
        NSRange(location: -1, length: 0),
        NSRange(location: 0, length: -1),
        NSRange(location: -5, length: -5),
        NSRange(location: NSNotFound, length: 0),
        NSRange(location: NSNotFound, length: 3),
        NSRange(location: Int.max - 1, length: 5),
        NSRange(location: 2, length: Int.max),
        NSRange(location: 5, length: 0), // past the end of "Hi. " (4 units)
        NSRange(location: 2, length: 3)
    ]

    @Test(arguments: impossibleRanges)
    func anImpossibleSelectionBeforeInsertingNeverAnchorsOrCrashes(range: NSRange) {
        let platform = platform("Hi. ")
        platform.field = FieldSnapshot(text: "Hi. ", selection: range)
        let undoer = undoer(platform)

        #expect(undoer.snapshot(of: element) == nil)
        let invalid = FieldSnapshot(text: "Hi. ", selection: range)
        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: invalid) == nil)
    }

    @Test(arguments: impossibleRanges)
    func anImpossibleSelectionAfterInsertingNeverAnchorsOrCrashes(range: NSRange) {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        platform.field = FieldSnapshot(text: "Hi. Hello", selection: range)

        let anchor = undoer.anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID, before: before)

        #expect(anchor == nil)
        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))
    }

    @Test func aSelectionMustLieInsideTheText() {
        #expect(FieldSnapshot(text: "abc", selection: NSRange(location: 0, length: 3)).hasValidSelection)
        #expect(FieldSnapshot(text: "abc", selection: NSRange(location: 3, length: 0)).hasValidSelection)
        #expect(FieldSnapshot(text: "", selection: NSRange(location: 0, length: 0)).hasValidSelection)
        #expect(FieldSnapshot(text: "👋", selection: NSRange(location: 0, length: 2)).hasValidSelection)
        #expect(!FieldSnapshot(text: "👋", selection: NSRange(location: 0, length: 3)).hasValidSelection)
        #expect(!FieldSnapshot(text: "abc", selection: NSRange(location: -1, length: 0)).hasValidSelection)
        #expect(!FieldSnapshot(text: "abc", selection: NSRange(location: NSNotFound, length: 0)).hasValidSelection)
        #expect(!FieldSnapshot(text: "abc", selection: NSRange(location: 1, length: Int.max)).hasValidSelection)
    }

    // MARK: - Restoring

    @Test func restoresTheRawTextInPlaceWhenNothingHasMoved() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)

        let result = undoer.replace(anchor, with: "um hello world")

        #expect(result == .restored)
        #expect(platform.field?.text == "Hi. um hello world")
        #expect(platform.pasteboardString == "clipboard", "an in-place undo leaves the clipboard alone")
    }

    @Test func restoresInTheMiddleOfAField() {
        let platform = platform("Hi.  Bye.", caret: 4)
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)

        #expect(undoer.replace(anchor, with: "raw") == .restored)
        #expect(platform.field?.text == "Hi. raw Bye.")
    }

    @Test func countsUTF16UnitsForTextWithEmojiAndAccents() {
        let platform = platform("🙂 ")
        let undoer = undoer(platform)
        let anchor = insert("Café 👋 groet.", into: platform, using: undoer)

        #expect(undoer.replace(anchor, with: "cafe groet") == .restored)
        #expect(platform.field?.text == "🙂 cafe groet")
    }

    @Test func copiesInsteadWhenTheUserTypedAfterTheInsertion() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.field = FieldSnapshot(text: "Hi. Hello world. ok", selection: NSRange(location: 19, length: 0))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
        #expect(platform.field?.text == "Hi. Hello world. ok")
        #expect(platform.pasteboardString == "raw")
    }

    @Test func copiesInsteadWhenTheUserEditedTheInsertedText() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.field = FieldSnapshot(text: "Hi. Hello World.", selection: NSRange(location: 16, length: 0))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
        #expect(platform.field?.text == "Hi. Hello World.")
    }

    @Test func copiesInsteadWhenTheCaretMovedElsewhere() {
        let platform = platform("Hi.  Bye.", caret: 4)
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.field = FieldSnapshot(text: "Hi. Hello world. Bye.", selection: NSRange(location: 0, length: 0))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
    }

    @Test func copiesInsteadWhenTheUserSelectedText() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.field = FieldSnapshot(text: "Hi. Hello world.", selection: NSRange(location: 4, length: 12))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
    }

    /// The first `Hello.` was inserted and the anchor remembered caret 6. The
    /// user then deleted it and clicked to the end of what is left: the same
    /// text now ends at the same-looking place, but it is not what was inserted.
    @Test func copiesInsteadWhenAnEarlierMatchingOccurrenceTookItsPlace() {
        let platform = platform("Hello.", caret: 0)
        let undoer = undoer(platform)
        let anchor = insert("Hello.", into: platform, using: undoer)
        #expect(platform.field?.text == "Hello.Hello.")
        #expect(anchor?.caret == 6)
        platform.field = FieldSnapshot(text: "Hello.", selection: NSRange(location: 6, length: 0))

        let result = undoer.replace(anchor, with: "raw")

        #expect(result == .copiedToClipboard(.textChanged))
        #expect(platform.field?.text == "Hello.", "the older occurrence must survive")
        #expect(platform.accessibilityWrites == ["Hello."], "only the original insertion wrote")
    }

    @Test func copiesInsteadWhenTheFrontmostAppChanged() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.frontmostBundleID = "com.other"

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.appChanged))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites == ["Hello world."])
    }

    @Test func copiesInsteadWhenEchoNodeIsInFront() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.frontmostBundleID = "com.echonode"

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.appChanged))
    }

    @Test func copiesInsteadWhenAnotherFieldIsFocused() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.focusedElementMatches = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.fieldChanged))
        #expect(platform.accessibilityWrites == ["Hello world."])
    }

    @Test func copiesInsteadWhenTheFieldCanNoLongerBeRead() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.field = nil

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))
    }

    @Test func aMissingAnchorOnlyCopies() {
        let platform = platform("Hi. Hello world.")

        #expect(undoer(platform).replace(nil, with: "raw") == .copiedToClipboard(.notVerifiable))
        #expect(platform.pasteboardString == "raw")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    // MARK: - Failing partway

    @Test func copiesAndRestoresTheCaretWhenTheFieldWillNotTakeTheSelection() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.selectionAccepts = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notEditable))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites == ["Hello world."])
    }

    @Test func copiesWhenTheFieldRefusesTheWriteAndPutsTheCaretBack() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.accessibilityAccepts = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notEditable))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.field?.selection == NSRange(location: 16, length: 0))
        #expect(platform.pasteboardString == "raw")
    }

    /// Setting the selection is an Accessibility round trip. If the user
    /// switches apps during it, the write must not go to the field left behind,
    /// and the selection must not be touched again once the field lost focus.
    @Test func doesNotWriteWhenTheAppChangesWhileTheSelectionIsBeingSet() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.onSetSelection = { platform.frontmostBundleID = "com.other" }

        let result = undoer.replace(anchor, with: "raw")

        #expect(result == .copiedToClipboard(.appChanged))
        #expect(platform.accessibilityWrites == ["Hello world."], "nothing was written after the app changed")
        #expect(platform.selectionRequests.count == 1, "the selection was not put back after focus was lost")
        #expect(platform.pasteboardString == "raw")
    }

    @Test func doesNotWriteWhenFocusMovesWhileTheSelectionIsBeingSet() {
        let platform = platform("Hi. ")
        let undoer = undoer(platform)
        let anchor = insert("Hello world.", into: platform, using: undoer)
        platform.onSetSelection = { platform.focusedElementMatches = false }

        let result = undoer.replace(anchor, with: "raw")

        #expect(result == .copiedToClipboard(.fieldChanged))
        #expect(platform.accessibilityWrites == ["Hello world."])
        #expect(platform.selectionRequests.count == 1)
    }
}
