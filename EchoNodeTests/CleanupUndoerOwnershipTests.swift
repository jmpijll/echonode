import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

/// EchoNode's own windows are never read, anchored or edited, whatever app the
/// system reports as frontmost.
@MainActor
struct CleanupUndoerOwnershipTests {
    private let element = AXUIElementCreateSystemWide()

    private func platform() -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app", pasteboardString: "clipboard")
        platform.field = FieldSnapshot(text: "Hi. ", selection: NSRange(location: 4, length: 0))
        return platform
    }

    private func undoer(_ platform: FakeInsertionPlatform) -> CleanupUndoer {
        CleanupUndoer(platform: platform, ownBundleID: "com.echonode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
    }

    @Test func anElementOwnedByEchoNodeIsNeverReadOrEdited() {
        let platform = platform()
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello world.", on: element)
        let anchor = undoer.anchor(afterInserting: "Hello world.", element: element, bundleID: "com.app", before: before)
        #expect(anchor != nil)

        // The scratchpad took focus while another app was still reported frontmost.
        platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID

        #expect(undoer.snapshot(of: element) == nil)
        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.appChanged))
        #expect(platform.field?.text == "Hi. Hello world.")
        #expect(platform.accessibilityWrites == ["Hello world."])
    }

    @Test func doesNotAnchorAnElementEchoNodeOwns() {
        let platform = platform()
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: "com.app", before: before) == nil)
    }

    @Test func doesNotReadAnElementWhoseOwnerCannotBeTold() {
        let platform = platform()
        platform.elementProcessID = nil
        #expect(undoer(platform).snapshot(of: element) == nil)
    }
}
