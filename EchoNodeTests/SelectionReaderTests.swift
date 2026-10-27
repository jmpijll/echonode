@testable import EchoNode
import Foundation
import Testing

/// The selection that Command Mode, Transforms and Casing rewrite is read only
/// from a field that is provably not protected, and the verdict comes first.
@MainActor
struct SelectionReaderTests {
    private func platform(selected: String? = "some selected text") -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.selectedTextValue = selected
        return platform
    }

    @Test func aNormalFieldIsReadOnceAfterTheVerdict() {
        let platform = platform()

        #expect(SelectionReader(platform: platform).read() == .text("some selected text"))

        #expect(platform.readLog == ["verdict", "selection"])
    }

    @Test(arguments: [SecureVerdict.secure, .unknown])
    func aPasswordProtectedOrUnclassifiableFieldIsNeverRead(verdict: SecureVerdict) {
        let platform = platform()
        platform.secureAnswer = verdict

        #expect(SelectionReader(platform: platform).read() == .refused)

        #expect(platform.readLog == ["verdict"], "no selection and no other attribute was read")
    }

    @Test func nothingSelectedIsNotARefusal() {
        #expect(SelectionReader(platform: platform(selected: nil)).read() == .nothing)
        #expect(SelectionReader(platform: platform(selected: "")).read() == .nothing)
    }

    @Test func nothingFocusedReadsNothing() {
        let platform = platform()
        platform.focusedElementValue = nil

        #expect(SelectionReader(platform: platform).read() == .nothing)

        #expect(platform.readLog.isEmpty)
    }

    @Test func theRefusalHasAStatusLineAndAFlash() {
        #expect(CommandOutcome.protectedField.hudFlash == .protectedFieldNotRead)
        #expect(!CommandOutcome.protectedField.statusDescription.isEmpty)
        #expect(HUDFlash.protectedFieldNotRead.isProblem)
        #expect(!HUDFlash.protectedFieldNotRead.message.isEmpty)
    }
}
