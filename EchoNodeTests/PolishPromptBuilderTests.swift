@testable import EchoNode
import Testing

struct PolishPromptBuilderTests {
    // MARK: - shouldAttempt

    @Test func attemptsWhenAvailableIntensityOnAndTextNonEmpty() {
        #expect(PolishPromptBuilder.shouldAttempt(isAvailable: true, intensity: .standard, text: "hello"))
    }

    @Test func skipsWhenModelUnavailable() {
        #expect(!PolishPromptBuilder.shouldAttempt(isAvailable: false, intensity: .standard, text: "hello"))
    }

    @Test func skipsWhenIntensityIsOff() {
        #expect(!PolishPromptBuilder.shouldAttempt(isAvailable: true, intensity: .off, text: "hello"))
    }

    @Test func skipsWhenTextIsEmpty() {
        #expect(!PolishPromptBuilder.shouldAttempt(isAvailable: true, intensity: .standard, text: ""))
    }

    // MARK: - languageHint

    @Test func languageHintUsesTheExplicitlySelectedLanguageAndIsCertain() {
        let hint = PolishPromptBuilder.languageHint(selected: DictationLanguage(isoCode: "nl"), detectedCode: nil)
        #expect(hint?.text == DictationLanguage(isoCode: "nl").englishName)
        #expect(hint?.isCertain == true)
    }

    @Test func languageHintFallsBackToTheDetectedLanguageWhenAutoAndIsNotCertain() {
        let hint = PolishPromptBuilder.languageHint(selected: .auto, detectedCode: "nl")
        #expect(hint?.text == DictationLanguage(isoCode: "nl").englishName)
        #expect(hint?.isCertain == false)
    }

    @Test func languageHintIsNilWhenAutoAndNothingWasDetected() {
        #expect(PolishPromptBuilder.languageHint(selected: .auto, detectedCode: nil) == nil)
    }

    @Test func languageHintPrefersTheExplicitSelectionOverADetectedCode() {
        // Shouldn't happen in practice (an explicit selection is passed
        // straight to the ASR engine, so it wouldn't also report a detected
        // code), but the explicit choice should win if it ever did.
        let hint = PolishPromptBuilder.languageHint(selected: DictationLanguage(isoCode: "nl"), detectedCode: "en")
        #expect(hint?.text == DictationLanguage(isoCode: "nl").englishName)
        #expect(hint?.isCertain == true)
    }

    // MARK: - instructions

    @Test func instructionsEmbedToneAndIntensityDescriptions() {
        let instructions = PolishPromptBuilder.instructions(intensity: .aggressive, tone: .excited, languageHint: nil)
        #expect(instructions.contains(ToneStyle.excited.promptDescription))
        #expect(instructions.contains(CleanupIntensity.aggressive.promptDescription))
    }

    @Test func instructionsAskToPreserveListFormatting() {
        // M5's ListFormatter output shouldn't get "helpfully" reformatted or
        // renumbered away by the polish pass.
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: nil)
        #expect(instructions.localizedCaseInsensitiveContains("list"))
    }

    @Test func instructionsForbidTranslation() {
        // Regression: dictating in Dutch was coming out as English — the
        // model was "helpfully" translating instead of just rewording.
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: nil)
        #expect(instructions.localizedCaseInsensitiveContains("translat"))
    }

    @Test func instructionsForbidAnsweringQuestions() {
        // Regression: dictating a question produced an answer to that
        // question instead of the question itself.
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: nil)
        #expect(instructions.localizedCaseInsensitiveContains("question"))
        #expect(instructions.localizedCaseInsensitiveContains("answer"))
    }

    @Test func instructionsEmbedTheLanguageHintWhenProvided() {
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: true)
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: hint)
        #expect(instructions.contains("Dutch"))
    }

    @Test func instructionsAssertTheHintConfidentlyWhenCertain() {
        // Explicit user selection — the "confirm"/no-hedging wording.
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: true)
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: hint)
        #expect(instructions.contains("Silently confirm the input is in Dutch"))
    }

    @Test func instructionsHedgeTheHintWhenUncertain() {
        // M26: a *detected*, not user-selected, language is a guess, not a
        // fact — the wording must let the model override it when the actual
        // words disagree, instead of asserting a possibly-false premise.
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: false)
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual, languageHint: hint)
        #expect(!instructions.contains("Silently confirm the input is in Dutch"))
        #expect(instructions.contains("Dutch"))
        #expect(instructions.localizedCaseInsensitiveContains("not always correct"))
    }

    // MARK: - prompt

    @Test func promptForbidsTranslatingAndAnswering() {
        let prompt = PolishPromptBuilder.prompt(text: "hello world", context: nil)
        #expect(prompt.contains("hello world"))
        #expect(prompt.localizedCaseInsensitiveContains("translat"))
        #expect(prompt.localizedCaseInsensitiveContains("answer"))
    }

    @Test func promptTreatsEmptyContextAsNoContext() {
        let withEmptyContext = PolishPromptBuilder.prompt(text: "hello world", context: "")
        let withNilContext = PolishPromptBuilder.prompt(text: "hello world", context: nil)
        #expect(withEmptyContext == withNilContext)
    }

    @Test func promptEmbedsBothContextAndText() {
        let prompt = PolishPromptBuilder.prompt(text: "new sentence", context: "previous text")
        #expect(prompt.contains("previous text"))
        #expect(prompt.contains("new sentence"))
    }

    // MARK: - stripMarkdownArtifacts

    @Test func stripsWholeStringBoldWrapping() {
        #expect(PolishPromptBuilder.stripMarkdownArtifacts("**hello world**") == "hello world")
    }

    @Test func stripsPartialBoldWrapping() {
        #expect(PolishPromptBuilder.stripMarkdownArtifacts("This is **important**, really.") == "This is important, really.")
    }

    @Test func stripsUnderscoreEmphasis() {
        #expect(PolishPromptBuilder.stripMarkdownArtifacts("__hello world__") == "hello world")
    }

    @Test func leavesPlainTextUnchanged() {
        #expect(PolishPromptBuilder.stripMarkdownArtifacts("hello world") == "hello world")
    }
}
