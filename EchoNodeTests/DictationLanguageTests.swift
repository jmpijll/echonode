@testable import EchoNode
import Testing

struct DictationLanguageTests {
    @Test func autoHasNoIsoCode() {
        #expect(DictationLanguage.auto.isoCode == nil)
        #expect(DictationLanguage.auto.id == "auto")
    }

    /// Locale-independent on purpose: `displayName` goes through the String
    /// Catalog, so it resolves to Dutch on a Dutch system (the owner's
    /// machine) and English on CI — asserting the English text here broke
    /// `make test` locally the moment the `nl` translation existed. What
    /// actually matters is that it never leaks the raw `"auto"` identifier.
    @Test func autoDisplayNameIsHumanReadable() {
        let name = DictationLanguage.auto.displayName
        #expect(!name.isEmpty)
        #expect(name.lowercased() != "auto")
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

    // MARK: - crossLanguageTargets (M54)

    @Test func crossLanguageTargetsAreExactlyTheFiveProvenLanguages() {
        let codes = Set(DictationLanguage.crossLanguageTargets.compactMap(\.isoCode))
        #expect(codes == ["en", "nl", "de", "fr", "es"])
    }

    @Test func crossLanguageTargetsNeverIncludesAuto() {
        #expect(!DictationLanguage.crossLanguageTargets.contains(.auto))
    }
}
