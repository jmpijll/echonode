@testable import EchoNode
import Testing

/// M54: only the no-op short-circuits are safely unit-testable — a real
/// translate call needs the live Translation framework (a downloaded
/// language pack, an on-device model), the same "no unit tests for real
/// system state" precedent every other framework-backed engine in this
/// codebase already follows (`VoiceLockModel`, `VocabularyBoostingModel`,
/// the ASR engines themselves). What's tested here matters precisely
/// because it's the difference between "did nothing" and "made a real,
/// possibly slow, possibly failing framework call" for the overwhelmingly
/// common case (dictating in the language you already translate into).
@MainActor
struct DictationTranslatorTests {
    @Test func sameSourceAndTargetIsANoOp() async {
        let translator = DictationTranslator()
        let result = await translator.translate("hello world", from: "en", to: "en")
        #expect(result == "hello world")
    }

    @Test func emptyTextIsANoOpEvenForADifferentPair() async {
        let translator = DictationTranslator()
        let result = await translator.translate("", from: "nl", to: "en")
        #expect(result == "")
    }
}

@MainActor
private final class FakeTranslator: DictationTranslating {
    var result: String?
    private(set) var targets: [String] = []

    init(result: String?) {
        self.result = result
    }

    func translate(_ text: String, from sourceCode: String, to targetCode: String) async -> String? {
        targets.append(targetCode)
        return result
    }
}

@MainActor
struct DictationEnhancerTranslationTests {
    private let dutch = DictationLanguage(isoCode: "nl")
    private let english = DictationLanguage(isoCode: "en")

    @Test func successfulTranslationLabelsTheTextWithTheTargetLanguage() async {
        let translator = FakeTranslator(result: "good morning")

        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: translator
        )

        #expect(step.text == "good morning")
        #expect(step.language == english)
        #expect(translator.targets == ["en"])
    }

    @Test func failedTranslationKeepsTheSourceTextAndItsOwnLanguage() async {
        let translator = FakeTranslator(result: nil)

        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: translator
        )

        #expect(step.text == "goedemorgen")
        #expect(step.language == dutch)
    }

    @Test func failedTranslationOfAutoDetectedSpeechLeavesTheHintToTheDetectedLanguage() async {
        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: .auto, from: "nl", to: english, using: FakeTranslator(result: nil)
        )
        let hint = PolishPromptBuilder.languageHint(selected: step.language, detectedCode: "nl")

        #expect(hint?.text == dutch.englishName)
        #expect(hint?.isCertain == false)
    }

    @Test func successfulTranslationGivesACertainTargetLanguageHint() async {
        let step = await DictationEnhancer.translatedForPolish(
            "goedemorgen", language: dutch, from: "nl", to: english, using: FakeTranslator(result: "good morning")
        )
        let hint = PolishPromptBuilder.languageHint(selected: step.language, detectedCode: "nl")

        #expect(hint?.text == english.englishName)
        #expect(hint?.isCertain == true)
    }
}
