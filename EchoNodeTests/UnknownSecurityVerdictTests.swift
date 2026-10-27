import ApplicationServices
@testable import EchoNode
import Foundation
import SwiftData
import Testing

/// An element whose security can't be established is unreadable to every
/// consumer: undo, word learning and polish context read nothing from it, and
/// the verdict is always asked first.
@MainActor
struct UnknownSecurityVerdictTests {
    private let element = AXUIElementCreateSystemWide()

    private func platform() -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.field = FieldSnapshot(text: "Hi. ", selection: NSRange(location: 4, length: 0))
        return platform
    }

    private func undoer(_ platform: FakeInsertionPlatform) -> CleanupUndoer {
        CleanupUndoer(platform: platform, ownBundleID: "com.echonode", ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
    }

    @Test(arguments: [SecureVerdict.secure, .unknown])
    func undoNeverReadsTheFieldBeforeInserting(verdict: SecureVerdict) {
        let platform = platform()
        platform.secureAnswer = verdict

        #expect(undoer(platform).snapshot(of: element) == nil)

        #expect(platform.readLog == ["verdict"])
    }

    @Test(arguments: [SecureVerdict.secure, .unknown])
    func undoNeverReadsTheFieldAfterInsertingOrAnchorsIt(verdict: SecureVerdict) {
        let platform = platform()
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        platform.secureAnswer = verdict

        #expect(undoer.anchor(afterInserting: "Hello", element: element, bundleID: "com.app", before: before) == nil)

        #expect(platform.readLog == ["verdict", "snapshot", "verdict"], "after the first read, only the verdict")
    }

    @Test func anElementThatBecomesUnknownIsNotEdited() {
        let platform = platform()
        let undoer = undoer(platform)
        let before = undoer.snapshot(of: element)
        _ = platform.setSelectedText("Hello", on: element)
        let anchor = undoer.anchor(afterInserting: "Hello", element: element, bundleID: "com.app", before: before)
        #expect(anchor != nil)
        platform.secureAnswer = .unknown

        #expect(undoer.replace(anchor, with: "raw") == .copiedToClipboard(.notVerifiable))

        #expect(platform.accessibilityWrites == ["Hello"])
        #expect(platform.selectionRequests.isEmpty)
    }

    @Test(arguments: [SecureVerdict.secure, .unknown])
    func theLearnerEndsWithoutReadingAnElementItCannotVouchFor(verdict: SecureVerdict) async throws {
        let harness = try LearnerHarness()
        harness.begin()
        harness.platform.secureAnswer = verdict

        await harness.ticks(3)

        #expect(!harness.learner.isWatching)
        #expect(harness.platform.snapshotRequests.isEmpty)
        #expect(harness.platform.readLog.allSatisfy { $0 == "verdict" })
    }
}
