import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

/// When the text of the field a dictation goes into is read for AI polish, and
/// when it is not touched at all. Everything through `FakeInsertionPlatform`,
/// so no Accessibility permission is needed.
@MainActor
struct FieldContextReaderTests {
    private let element = AXUIElementCreateSystemWide()

    private func platform(text: String = "Dear Sam, thanks for") -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.field = FieldSnapshot(text: text, selection: NSRange(location: text.utf16.count, length: 0))
        return platform
    }

    private func reader(_ platform: FakeInsertionPlatform) -> FieldContextReader {
        FieldContextReader(platform: platform, ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
    }

    private func destination(
        element: AXUIElement? = AXUIElementCreateSystemWide(), bundleID: String? = "com.app", ownApp: OwnAppDestination? = nil
    ) -> InsertionDestination {
        InsertionDestination(bundleID: bundleID, url: nil, element: element, ownApp: ownApp)
    }

    private func pinned(_ platform: FakeInsertionPlatform) -> PinnedField? {
        reader(platform).pin(destination())
    }

    // MARK: - Pinning

    @Test func pinningReadsNoText() {
        let platform = platform()

        #expect(pinned(platform) != nil)

        #expect(platform.readLog.isEmpty)
    }

    @Test func thereIsNothingToPinWithoutAnElementAnAppOrWhenItIsEchoNodesOwn() {
        let platform = platform()
        let reader = reader(platform)

        #expect(reader.pin(destination(element: nil)) == nil)
        #expect(reader.pin(destination(bundleID: nil)) == nil)
        #expect(reader.pin(destination(ownApp: .refused)) == nil)
        platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID
        #expect(reader.pin(destination()) == nil)
        platform.elementProcessID = nil
        #expect(reader.pin(destination()) == nil)
        #expect(platform.readLog.isEmpty)
    }

    // MARK: - Reading

    @Test func theStillFocusedFieldIsReadOnceAfterTheSecurityVerdict() {
        let platform = platform()
        let field = pinned(platform)

        #expect(reader(platform).contextForPolish(in: field) == "Dear Sam, thanks for")

        #expect(platform.valueReads == 1)
        #expect(platform.readLog == ["verdict", "text"], "nothing is read before the verdict")
    }

    @Test func noPinnedFieldReadsNothing() {
        let platform = platform()

        #expect(reader(platform).contextForPolish(in: nil) == nil)

        #expect(platform.readLog.isEmpty)
    }

    @Test func switchingToAnotherAppMeanwhileReadsNothing() {
        let platform = platform()
        let field = pinned(platform)
        platform.frontmostBundleID = "com.other"

        #expect(reader(platform).contextForPolish(in: field) == nil)

        #expect(platform.readLog.isEmpty, "polish runs without context; the new app's field is never read")
    }

    @Test func movingToAnotherFieldMeanwhileReadsNothing() {
        let platform = platform()
        let field = pinned(platform)
        platform.focusedElementMatches = false

        #expect(reader(platform).contextForPolish(in: field) == nil)

        #expect(platform.readLog.isEmpty)
    }

    @Test func anElementWhoseOwnerChangedMeanwhileReadsNothing() {
        let platform = platform()
        let field = pinned(platform)
        platform.elementProcessID = FakeInsertionPlatform.otherAppProcessID + 1

        #expect(reader(platform).contextForPolish(in: field) == nil)
        platform.elementProcessID = nil
        #expect(reader(platform).contextForPolish(in: field) == nil)
        platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID
        #expect(reader(platform).contextForPolish(in: field) == nil)

        #expect(platform.readLog.isEmpty)
    }

    @Test(arguments: [SecureVerdict.secure, .unknown])
    func aPasswordFieldOrOneWeCannotTellIsNeverRead(verdict: SecureVerdict) {
        let platform = platform(text: "hunter2")
        let field = pinned(platform)
        platform.secureAnswer = verdict

        #expect(reader(platform).contextForPolish(in: field) == nil)

        #expect(platform.readLog == ["verdict"], "only the verdict was asked; no text, no selection")
    }

    @Test func anEmptyFieldGivesNoContext() {
        let platform = platform(text: "")
        #expect(reader(platform).contextForPolish(in: pinned(platform)) == nil)
    }

    @Test func aLongFieldIsCutToItsLastCharacters() {
        let platform = platform(text: String(repeating: "a", count: 5000) + "END")

        let text = reader(platform).contextForPolish(in: pinned(platform))

        #expect(text?.count == FieldContextReader.maxLength)
        #expect(text?.hasSuffix("END") == true)
    }
}
