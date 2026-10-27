import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

@MainActor
struct CleanupUndoerTests {
    private static let bundleID = "com.app"
    private let element = AXUIElementCreateSystemWide()

    /// A field holding `before` + the inserted text + `after`, caret right
    /// after the inserted text — the state a successful insertion leaves.
    private func platform(before: String = "Hi. ", inserted: String, after: String = "") -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: Self.bundleID, pasteboardString: "clipboard")
        platform.field = FieldSnapshot(
            text: before + inserted + after, selection: NSRange(location: (before + inserted).utf16.count, length: 0)
        )
        return platform
    }

    private func undoer(_ platform: FakeInsertionPlatform) -> CleanupUndoer {
        CleanupUndoer(platform: platform, ownBundleID: "com.echonode")
    }

    // MARK: - Anchoring

    @Test func anchorsWhenTheFieldShowsTheInsertionEndingAtTheCaret() {
        let platform = platform(inserted: "Hello world.")
        let anchor = undoer(platform).anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        #expect(anchor?.caret == "Hi. Hello world.".utf16.count)
    }

    @Test func doesNotAnchorWithoutAnElementOrAnApp() {
        let platform = platform(inserted: "Hello")
        #expect(undoer(platform).anchor(afterInserting: "Hello", element: nil, bundleID: Self.bundleID) == nil)
        #expect(undoer(platform).anchor(afterInserting: "Hello", element: element, bundleID: nil) == nil)
    }

    @Test func doesNotAnchorInEchoNodeItself() {
        let platform = platform(inserted: "Hello")
        #expect(undoer(platform).anchor(afterInserting: "Hello", element: element, bundleID: "com.echonode") == nil)
    }

    @Test func doesNotAnchorWhenTheFieldCannotBeRead() {
        let platform = platform(inserted: "Hello")
        platform.field = nil
        #expect(undoer(platform).anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID) == nil)
    }

    @Test func doesNotAnchorWhenTheFieldDoesNotShowTheInsertedText() {
        let platform = platform(inserted: "Hello")
        // The app rewrote what was inserted (auto-capitalization, smart quotes).
        #expect(undoer(platform).anchor(afterInserting: "hello", element: element, bundleID: Self.bundleID) == nil)
    }

    @Test func doesNotAnchorWhenTheInsertionLeftASelection() {
        let platform = platform(inserted: "Hello")
        platform.field = FieldSnapshot(text: "Hi. Hello", selection: NSRange(location: 4, length: 5))
        #expect(undoer(platform).anchor(afterInserting: "Hello", element: element, bundleID: Self.bundleID) == nil)
    }

    // MARK: - Restoring

    @Test func restoresTheRawTextInPlaceWhenNothingHasMoved() {
        let platform = platform(inserted: "Hello world.", after: " Bye.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        // Caret sits mid-text for this case: the insertion was followed by more text.
        #expect(anchor != nil)

        let result = undoer.replace(anchor, with: "um hello world")

        #expect(result == .restored)
        #expect(platform.field?.text == "Hi. um hello world Bye.")
        #expect(platform.pasteboardString == "clipboard", "an in-place undo leaves the clipboard alone")
    }

    @Test func countsUTF16UnitsForTextWithEmojiAndAccents() {
        let inserted = "Café 👋 groet."
        let platform = platform(before: "🙂 ", inserted: inserted)
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: inserted, element: element, bundleID: Self.bundleID)

        #expect(undoer.replace(anchor, with: "cafe groet") == .restored)
        #expect(platform.field?.text == "🙂 cafe groet")
    }

    @Test func copiesInsteadWhenTheUserTypedAfterTheInsertion() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        // The user types " ok" → the caret moves on and the tail no longer matches.
        platform.field = FieldSnapshot(text: "Hi. Hello world. ok", selection: NSRange(location: 19, length: 0))

        let result = undoer.replace(anchor, with: "raw")

        #expect(result == .copiedToClipboard(.textChanged))
        #expect(platform.field?.text == "Hi. Hello world. ok")
        #expect(platform.pasteboardString == "raw")
    }

    @Test func copiesInsteadWhenTheUserEditedTheInsertedText() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.field = FieldSnapshot(text: "Hi. Hello World.", selection: NSRange(location: 16, length: 0))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
        #expect(platform.field?.text == "Hi. Hello World.")
    }

    @Test func copiesInsteadWhenTheCaretMovedElsewhere() {
        let platform = platform(inserted: "Hello world.", after: " Bye.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.field = FieldSnapshot(text: "Hi. Hello world. Bye.", selection: NSRange(location: 0, length: 0))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
    }

    @Test func copiesInsteadWhenTheUserSelectedText() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.field = FieldSnapshot(text: "Hi. Hello world.", selection: NSRange(location: 4, length: 12))

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.textChanged))
    }

    @Test func copiesInsteadWhenTheFrontmostAppChanged() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.frontmostBundleID = "com.other"

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.appChanged))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    @Test func copiesInsteadWhenEchoNodeIsInFront() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.frontmostBundleID = "com.echonode"

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.appChanged))
    }

    @Test func copiesInsteadWhenAnotherFieldIsFocused() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.focusedElementMatches = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.fieldChanged))
        #expect(platform.accessibilityWrites.isEmpty)
    }

    @Test func copiesInsteadWhenTheFieldCanNoLongerBeRead() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.field = nil

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))
    }

    @Test func aMissingAnchorOnlyCopies() {
        let platform = platform(inserted: "Hello world.")

        #expect(undoer(platform).replace(nil, with: "raw") == .copiedToClipboard(.notVerifiable))
        #expect(platform.pasteboardString == "raw")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    @Test func copiesAndRestoresTheCaretWhenTheFieldWillNotTakeTheSelection() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.selectionAccepts = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notEditable))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites.isEmpty)
    }

    @Test func copiesWhenTheFieldRefusesTheWriteAndPutsTheCaretBack() {
        let platform = platform(inserted: "Hello world.")
        let undoer = undoer(platform)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: Self.bundleID)
        platform.accessibilityAccepts = false

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notEditable))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.field?.selection == NSRange(location: 16, length: 0))
        #expect(platform.pasteboardString == "raw")
    }
}
