@testable import EchoNode
import Testing

struct EnhancementLanguageTests {
    @Test func resolvesExplicitEnglishSelection() {
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "en"), detectedCode: nil) == .english)
    }

    @Test func resolvesExplicitDutchSelection() {
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "nl"), detectedCode: nil) == .dutch)
    }

    // MARK: - German/French/Spanish (M21)

    @Test func resolvesExplicitGermanSelection() {
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "de"), detectedCode: nil) == .german)
    }

    @Test func resolvesExplicitFrenchSelection() {
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "fr"), detectedCode: nil) == .french)
    }

    @Test func resolvesExplicitSpanishSelection() {
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "es"), detectedCode: nil) == .spanish)
    }

    @Test func resolvesDetectedGermanCodeWhenNoExplicitSelection() {
        #expect(EnhancementLanguage.resolve(selected: .auto, detectedCode: "de") == .german)
    }

    @Test func explicitSelectionWinsOverADifferentDetectedCode() {
        // Mirrors PolishPromptBuilder.languageHint's resolution order.
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "fr"), detectedCode: "es") == .french)
    }

    // MARK: - Unknown / other

    @Test func resolvesToUnknownWithNoSignalAtAll() {
        #expect(EnhancementLanguage.resolve(selected: .auto, detectedCode: nil) == .unknown)
    }

    @Test func resolvesUnmappedLanguagesToOther() {
        // Italian has no cue-word table (M21 only covers German/French/Spanish).
        #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: "it"), detectedCode: nil) == .other)
    }

    // MARK: - isoCode (M54 — cross-language translation's source-language lookup)

    @Test func isoCodeRoundTripsEveryKnownLanguage() {
        for (language, code) in [
            (EnhancementLanguage.english, "en"), (.dutch, "nl"), (.german, "de"), (.french, "fr"), (.spanish, "es")
        ] {
            #expect(language.isoCode == code)
            #expect(EnhancementLanguage.resolve(selected: DictationLanguage(isoCode: code), detectedCode: nil) == language)
        }
    }

    @Test func isoCodeIsNilForUnknownAndOther() {
        #expect(EnhancementLanguage.unknown.isoCode == nil)
        #expect(EnhancementLanguage.other.isoCode == nil)
    }
}
