import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

/// When the focused field's text is read for AI polish, and when it is not
/// touched at all. Everything through `FakeInsertionPlatform`, so no
/// Accessibility permission is needed.
@MainActor
struct FieldContextReaderTests {
    private func platform(text: String = "Dear Sam, thanks for") -> FakeInsertionPlatform {
        let platform = FakeInsertionPlatform(frontmostBundleID: "com.app")
        platform.field = FieldSnapshot(text: text, selection: NSRange(location: text.utf16.count, length: 0))
        return platform
    }

    private func reader(_ platform: FakeInsertionPlatform) -> FieldContextReader {
        FieldContextReader(platform: platform, ownProcessID: FakeInsertionPlatform.echoNodeProcessID)
    }

    private func context(_ platform: FakeInsertionPlatform, intensity: CleanupIntensity = .standard, available: Bool = true) -> String? {
        reader(platform).contextForPolish(intensity: intensity, polishIsAvailable: available)
    }

    @Test func aNormalFieldWithPolishOnIsReadOnce() {
        let platform = platform()

        #expect(context(platform) == "Dear Sam, thanks for")
        #expect(platform.valueReads == 1)
    }

    @Test(arguments: [CleanupIntensity.light, .standard, .aggressive])
    func everyLevelAboveOffReadsTheField(intensity: CleanupIntensity) {
        let platform = platform()
        #expect(context(platform, intensity: intensity) == "Dear Sam, thanks for")
    }

    @Test func withPolishOffTheFieldIsNeverTouched() {
        let platform = platform()

        // Cleanup off — the level a per-app or per-site override resolves to as well.
        #expect(context(platform, intensity: .off) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func withoutTheOnDeviceModelTheFieldIsNeverTouched() {
        let platform = platform()

        #expect(context(platform, available: false) == nil)
        #expect(context(platform, intensity: .off, available: false) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func aPasswordFieldIsNeverRead() {
        let platform = platform(text: "hunter2")
        platform.isSecure = true

        #expect(context(platform) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func anElementEchoNodeOwnsIsNeverRead() {
        let platform = platform()
        platform.elementProcessID = FakeInsertionPlatform.echoNodeProcessID

        #expect(context(platform) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func anElementWhoseOwnerCannotBeToldIsNeverRead() {
        let platform = platform()
        platform.elementProcessID = nil

        #expect(context(platform) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func nothingFocusedReadsNothing() {
        let platform = platform()
        platform.focusedElementValue = nil

        #expect(context(platform) == nil)

        #expect(platform.valueReads == 0)
    }

    @Test func anEmptyFieldGivesNoContext() {
        #expect(context(platform(text: "")) == nil)
    }

    @Test func aLongFieldIsCutToItsLastCharacters() {
        let long = String(repeating: "a", count: 5000) + "END"

        let text = context(platform(text: long))

        #expect(text?.count == FieldContextReader.maxLength)
        #expect(text?.hasSuffix("END") == true)
    }

    // MARK: - The decision on its own

    @Test(arguments: [
        (true, CleanupIntensity.light, true), (true, .standard, true), (true, .aggressive, true), (true, .off, false),
        (false, .light, false), (false, .standard, false), (false, .aggressive, false), (false, .off, false)
    ])
    func contextIsConsumedOnlyWhenPolishRuns(available: Bool, intensity: CleanupIntensity, expected: Bool) {
        #expect(PolishPromptBuilder.consumesContext(isAvailable: available, intensity: intensity) == expected)
    }

    @Test func attemptingAPolishImpliesConsumingContext() {
        for intensity in CleanupIntensity.allCases {
            for available in [true, false]
                where PolishPromptBuilder.shouldAttempt(isAvailable: available, intensity: intensity, text: "x") {
                #expect(PolishPromptBuilder.consumesContext(isAvailable: available, intensity: intensity))
            }
        }
        #expect(!PolishPromptBuilder.shouldAttempt(isAvailable: true, intensity: .standard, text: ""))
    }
}
