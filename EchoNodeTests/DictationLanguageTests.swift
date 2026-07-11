@testable import EchoNode
import Testing

struct DictationLanguageTests {
    @Test func autoHasNoIsoCode() {
        #expect(DictationLanguage.auto.isoCode == nil)
        #expect(DictationLanguage.auto.id == "auto")
    }

    @Test func autoDisplayNameIsHumanReadable() {
        #expect(DictationLanguage.auto.displayName == "Auto-detect")
    }

    @Test func selectableStartsWithAuto() {
        #expect(DictationLanguage.selectable.first == .auto)
    }

    @Test func selectableIncludesDutchAndEnglish() {
        let codes = Set(DictationLanguage.selectable.compactMap(\.isoCode))
        #expect(codes.contains("nl"))
        #expect(codes.contains("en"))
    }

    @Test func namedLanguageIdIsItsIsoCode() {
        let dutch = DictationLanguage(isoCode: "nl")
        #expect(dutch.id == "nl")
    }
}
