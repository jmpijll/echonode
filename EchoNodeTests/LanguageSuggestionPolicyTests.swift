@testable import EchoNode
import Foundation
import Testing

@MainActor
struct LanguageSuggestionPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Sentences measured with `NLLanguageRecognizer` (see
    /// `measuredThresholdsMatchTheChangedLanguage`) — every one is five words
    /// or more and scores 0.907–1.000.
    private let english = "i think we should ship it on friday"
    private let dutch = "de vergadering is morgen om tien uur"
    private let german = "das treffen ist morgen um zehn uhr"
    private let french = "la réunion est demain à dix heures"
    private let spanish = "la reunión es mañana a las diez"

    private let supported: Set<String> = ["en", "nl", "de", "fr", "es"]
    /// Five words, 1.00 confidence, and Turkish is not one of the picker's 25.
    private let turkish = "toplantı yarın saat onda başlıyor"

    private func context(
        _ transcript: String,
        selected: String? = "en",
        override: Bool = false,
        confidence: Double = 0.99,
        supportedCodes: Set<String>? = nil,
        spokenCodes: Set<String>? = nil,
        translationOn: Bool = false,
        target: String? = "en",
        enabled: Bool = true,
        lastSuggestions: [String: Date] = [:]
    ) -> LanguageSuggestionPolicy.Context {
        let codes = [english: "en", dutch: "nl", german: "de", french: "fr", spanish: "es", turkish: "tr"]
        return LanguageSuggestionPolicy.Context(
            transcript: transcript,
            selectedLanguage: DictationLanguage(isoCode: selected),
            hasLanguageOverride: override,
            hypothesis: .init(languageCode: codes[transcript] ?? "nl", confidence: confidence),
            supportedLanguageCodes: supportedCodes ?? supported,
            spokenLanguageCodes: spokenCodes,
            isTranslationOn: translationOn,
            translationTarget: DictationLanguage(isoCode: target),
            isSuggestionEnabled: enabled,
            lastSuggestions: lastSuggestions,
            now: now
        )
    }

    private func decision(_ context: LanguageSuggestionPolicy.Context) -> LanguageSuggestionDecision {
        LanguageSuggestionPolicy().decision(for: context)
    }

    // MARK: - Suggesting

    @Test func suggestsTheLanguageTheDictationWasIn() {
        #expect(decision(context(dutch)) == .suggest(DictationLanguage(isoCode: "nl")))
        #expect(decision(context(german)) == .suggest(DictationLanguage(isoCode: "de")))
        #expect(decision(context(french)) == .suggest(DictationLanguage(isoCode: "fr")))
        #expect(decision(context(spanish)) == .suggest(DictationLanguage(isoCode: "es")))
        #expect(decision(context(english, selected: "nl")) == .suggest(DictationLanguage(isoCode: "en")))
    }

    @Test func theSuggestionCarriesTheDetectedLanguage() {
        #expect(decision(context(dutch)).suggestion?.language.isoCode == "nl")
        #expect(decision(context(dutch, selected: "nl")).suggestion == nil)
    }

    // MARK: - Exclusions

    @Test func onlyListedLanguagesAreSuggestedWhenAListExists() {
        #expect(decision(context(dutch, spokenCodes: ["nl"])) == .suggest(DictationLanguage(isoCode: "nl")))
        #expect(decision(context(dutch, spokenCodes: ["de"])) == .none(.notSpokenLanguage))
        #expect(decision(context(dutch, spokenCodes: [])) == .none(.notSpokenLanguage))
    }

    @Test func anAutoDetectSettingIsNeverSuggested() {
        #expect(decision(context(dutch, selected: nil)) == .none(.autoDetect))
    }

    @Test func theLanguageAlreadySelectedIsNotSuggested() {
        #expect(decision(context(dutch, selected: "nl")) == .none(.sameLanguage))
    }

    @Test func aPerAppLanguageOverrideIsNotSuggested() {
        // Changing the global setting would not change what this app uses.
        #expect(decision(context(dutch, selected: "en", override: true)) == .none(.appLanguageOverride))
    }

    @Test func aLanguageTheEngineCannotTranscribeIsNotSuggested() {
        // Apple Speech covers 33 locales, not the picker's whole 25.
        #expect(decision(context(dutch, supportedCodes: ["en", "de"])) == .none(.unsupportedByEngine))
    }

    @Test func aLanguageOutsideThePickerIsNotSuggested() {
        // The switch has to land on something the picker offers.
        #expect(decision(context(turkish, selected: "en")) == .none(.unsupportedByEngine))
    }

    @Test func turningTheOffersOffSilencesThem() {
        #expect(decision(context(dutch, enabled: false)) == .none(.turnedOff))
    }

    // MARK: - Cross-language dictation

    @Test func theTranslationSourceIsNotSuggested() {
        // The expected source: speaking the selected language with translation
        // on is exactly what the setup is for.
        #expect(decision(context(dutch, selected: "nl", translationOn: true, target: "en")) == .none(.sameLanguage))
    }

    @Test func theTranslationTargetIsNotSuggested() {
        // Speaking the language the text is translated *into* is still the
        // setup working as chosen — never offer to switch away from it.
        #expect(decision(context(dutch, selected: "en", translationOn: true, target: "nl")) == .none(.translationTarget))
    }

    @Test func aThirdLanguageStillGetsAnOfferWithTranslationOn() {
        #expect(
            decision(context(german, selected: "en", translationOn: true, target: "nl"))
                == .suggest(DictationLanguage(isoCode: "de"))
        )
    }

    @Test func theTranslationTargetIsSuggestedWhenTranslationIsOff() {
        #expect(
            decision(context(dutch, selected: "en", translationOn: false, target: "nl"))
                == .suggest(DictationLanguage(isoCode: "nl"))
        )
    }

    // MARK: - Length and confidence

    @Test func shortDictationsAreNeverSuggested() {
        // Four words, and the recognizer is certain — the floor still holds.
        #expect(decision(context("stuur mij het rapport", selected: "en")) == .none(.tooFewWords))
        // A single, highly confident word ("bitte" measures 0.962).
        #expect(decision(context("bitte", selected: "en")) == .none(.tooFewWords))
    }

    @Test func exactlyTheWordFloorIsEnough() {
        #expect(decision(context("een twee drie vier vijf", selected: "en")).suggestion?.language.isoCode == "nl")
    }

    @Test func anUnsureRecognizerIsNotTrusted() {
        let oneWordFloor = LanguageSuggestionPolicy(configuration: .init(minimumWords: 1))
        #expect(oneWordFloor.decision(for: context("hello world", confidence: 0.89)) == .none(.lowConfidence))
        #expect(oneWordFloor.decision(for: context("open the door", confidence: 0.89)) == .none(.lowConfidence))
    }

    @Test func emptyTextHasNothingToDetect() {
        #expect(decision(context("", selected: "en")) == .none(.tooFewWords))
        #expect(decision(context("   \n\t ", selected: "en")) == .none(.tooFewWords))
    }

    // MARK: - Rate limit

    @Test func theSameLanguageIsOfferedOnlyOnceADay() {
        let yesterday = now.addingTimeInterval(-23 * 60 * 60)
        #expect(decision(context(dutch, lastSuggestions: ["nl": yesterday])) == .none(.suggestedRecently))
    }

    @Test func theOfferComesBackAfterADay() {
        let longAgo = now.addingTimeInterval(-25 * 60 * 60)
        #expect(
            decision(context(dutch, lastSuggestions: ["nl": longAgo]))
                == .suggest(DictationLanguage(isoCode: "nl"))
        )
    }

    @Test func aDifferentLanguageIsStillOffered() {
        let justNow = now.addingTimeInterval(-60)
        #expect(
            decision(context(dutch, lastSuggestions: ["de": justNow]))
                == .suggest(DictationLanguage(isoCode: "nl"))
        )
    }

    // MARK: - The thresholds themselves

    @Test func confidenceBoundaryIsInclusive() {
        #expect(decision(context(dutch, confidence: 0.899)) == .none(.lowConfidence))
        #expect(decision(context(dutch, confidence: 0.9)) == .suggest(DictationLanguage(isoCode: "nl")))
    }

    @Test func recognizerMeasuresShortMultilingualExamples() throws {
        for text in [english, dutch, german, french, spanish, "open the door", "hello world"] {
            let hypothesis = try #require(TranscriptLanguageDetector.hypothesis(text))
            #expect((0 ... 1).contains(hypothesis.confidence))
        }
    }
}
