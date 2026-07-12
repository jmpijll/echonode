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

    // MARK: - englishName

    /// `englishName` feeds `PolishPromptBuilder`'s AI polish language hint,
    /// tuned and live-verified against English language names — it must
    /// stay fixed regardless of the app's own display locale, unlike
    /// `displayName` which intentionally follows `Locale.current`.
    @Test func englishNameIsAlwaysEnglishRegardlessOfLocale() {
        #expect(DictationLanguage(isoCode: "nl").englishName == "Dutch")
        #expect(DictationLanguage(isoCode: "de").englishName == "German")
    }

    @Test func autoEnglishNameIsHumanReadable() {
        #expect(DictationLanguage.auto.englishName == "the detected language")
    }
}
