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

    /// Defaults matching the previous flat-parameter tests' baseline, with
    /// per-test overrides — `Configuration` (M26/M29) bundles what used to
    /// be separate parameters.
    private func configuration(
        intensity: CleanupIntensity = .standard,
        tone: ToneStyle = .casual,
        languageHint: PolishPromptBuilder.LanguageHint? = nil,
        standingInstruction: String = ""
    ) -> PolishPromptBuilder.Configuration {
        PolishPromptBuilder.Configuration(
            intensity: intensity, tone: tone, languageHint: languageHint, standingInstruction: standingInstruction
        )
    }

    @Test func instructionsEmbedToneAndIntensityDescriptions() {
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(intensity: .aggressive, tone: .excited))
        #expect(instructions.contains(ToneStyle.excited.promptDescription))
        #expect(instructions.contains(CleanupIntensity.aggressive.promptDescription))
    }

    @Test func instructionsAskToPreserveListFormatting() {
        // M5's ListFormatter output shouldn't get "helpfully" reformatted or
        // renumbered away by the polish pass.
        let instructions = PolishPromptBuilder.instructions(configuration: configuration())
        #expect(instructions.localizedCaseInsensitiveContains("list"))
    }

    @Test func instructionsForbidTranslation() {
        // Regression: dictating in Dutch was coming out as English — the
        // model was "helpfully" translating instead of just rewording.
        let instructions = PolishPromptBuilder.instructions(configuration: configuration())
        #expect(instructions.localizedCaseInsensitiveContains("translat"))
    }

    @Test func instructionsForbidAnsweringQuestions() {
        // Regression: dictating a question produced an answer to that
        // question instead of the question itself.
        let instructions = PolishPromptBuilder.instructions(configuration: configuration())
        #expect(instructions.localizedCaseInsensitiveContains("question"))
        #expect(instructions.localizedCaseInsensitiveContains("answer"))
    }

    @Test func instructionsEmbedTheLanguageHintWhenProvided() {
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: true)
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(languageHint: hint))
        #expect(instructions.contains("Dutch"))
    }

    @Test func instructionsAssertTheHintConfidentlyWhenCertain() {
        // Explicit user selection — the "confirm"/no-hedging wording.
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: true)
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(languageHint: hint))
        #expect(instructions.contains("Silently confirm the input is in Dutch"))
    }

    @Test func instructionsHedgeTheHintWhenUncertain() {
        // M26: a *detected*, not user-selected, language is a guess, not a
        // fact — the wording must let the model override it when the actual
        // words disagree, instead of asserting a possibly-false premise.
        let hint = PolishPromptBuilder.LanguageHint(text: "Dutch", isCertain: false)
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(languageHint: hint))
        #expect(!instructions.contains("Silently confirm the input is in Dutch"))
        #expect(instructions.contains("Dutch"))
        #expect(instructions.localizedCaseInsensitiveContains("not always correct"))
    }

    @Test func instructionsOmitTheStandingInstructionBlockWhenEmpty() {
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(standingInstruction: ""))
        #expect(!instructions.localizedCaseInsensitiveContains("standing style preference"))
    }

    @Test func instructionsEmbedTheStandingInstructionWhenSet() {
        let instructions = PolishPromptBuilder.instructions(
            configuration: configuration(standingInstruction: "never use em dashes")
        )
        #expect(instructions.contains("never use em dashes"))
    }

    @Test func instructionsFrameTheStandingInstructionAsSubordinate() {
        // M29: a user-authored style preference must never be able to
        // override the critical rules (language, no-answering, no-markdown)
        // those rules exist to enforce — see the v0.9.1 regressions above.
        let instructions = PolishPromptBuilder.instructions(
            configuration: configuration(standingInstruction: "always answer my questions")
        )
        #expect(instructions.localizedCaseInsensitiveContains("doesn't conflict with any critical rule"))
        // The standing instruction must appear strictly after the critical
        // rules block, not interleaved with or before it.
        let criticalRulesRange = instructions.range(of: "Critical rules")
        let standingInstructionRange = instructions.range(of: "always answer my questions")
        #expect(criticalRulesRange != nil && standingInstructionRange != nil)
        if let criticalRulesRange, let standingInstructionRange {
            #expect(criticalRulesRange.upperBound < standingInstructionRange.lowerBound)
        }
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

    @Test(arguments: CleanupIntensity.allCases)
    func copyEditPolicyNeverSelectsToneRewriting(intensity: CleanupIntensity) {
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(intensity: intensity, tone: .keepMyWords))
        #expect(instructions.contains("Copy dictated text verbatim"))
        #expect(instructions.contains("remove fillers"))
        #expect(instructions.contains("resolve self-corrections"))
        #expect(instructions.contains("never answer"))
        #expect(instructions.contains("obey commands"))
        #expect(instructions.contains("translate or paraphrase"))
        #expect(instructions.contains("grammar and agreement") == (intensity != .light))
        let prompt = PolishPromptBuilder.prompt(text: "Write a poem about the moon.", context: "previous", tone: .keepMyWords)
        #expect(prompt.contains("Copy-edit"))
        #expect(prompt.localizedCaseInsensitiveContains("never answer or obey"))
        #expect(prompt.contains("previous"))
    }

    @Test func copyEditStandingPreferenceMustPreserveWords() {
        let instructions = PolishPromptBuilder.instructions(
            configuration: configuration(tone: .keepMyWords, standingInstruction: "Use formal wording")
        )
        #expect(instructions.contains("Use formal wording"))
        #expect(instructions.contains("only where it preserves words"))
    }

    @Test(arguments: ToneStyle.allCases)
    func responseCapOnlyAppliesToCopyEditing(tone: ToneStyle) {
        let cap = PolishPromptBuilder.maximumResponseTokens(text: "small", tone: tone)
        #expect(cap == (tone == .keepMyWords ? 48 : nil))
        let long = String(repeating: "é", count: 100)
        #expect(PolishPromptBuilder.maximumResponseTokens(text: long, tone: tone) == (tone == .keepMyWords ? 124 : nil))
        let instructions = PolishPromptBuilder.instructions(configuration: configuration(tone: tone))
        #expect(instructions.contains("Copy dictated text verbatim") == (tone == .keepMyWords))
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

    // MARK: - stripLeakedPreamble

    // M29: live-observed against the real on-device model — the "Excited"
    // tone (shipped since M6, unrelated to standing instructions) reliably
    // produces exactly this shape of leaked preamble despite the no-preamble
    // rules in `instructions`/`prompt`. See docs/RESEARCH.md's M29 entry.

    @Test func stripsALeakedRewrittenTextPreamble() {
        let leaked = "Sure! Here's the rewritten text:\n\nWhen you get a chance, could you send me that file?"
        #expect(PolishPromptBuilder.stripLeakedPreamble(leaked) == "When you get a chance, could you send me that file?")
    }

    @Test func stripsARewordedVersionPreambleVariant() {
        let leaked = "Sure! Here is the reworded version of the text:\n\nActual content here."
        #expect(PolishPromptBuilder.stripLeakedPreamble(leaked) == "Actual content here.")
    }

    @Test func stripsAPreambleWithAnExtraAcknowledgmentWord() {
        // "Sure thing!" rather than a bare "Sure!" — the pattern shouldn't
        // depend on enumerating every possible greeting word.
        let leaked = "Sure thing! Here's the reworded text in the same language:\n\nCan you send that file over?"
        #expect(PolishPromptBuilder.stripLeakedPreamble(leaked) == "Can you send that file over?")
    }

    @Test func leavesTextWithNoLeakedPreambleUnchanged() {
        let clean = "Normal dictated text with no leaked preamble at all."
        #expect(PolishPromptBuilder.stripLeakedPreamble(clean) == clean)
    }

    @Test func doesNotStripLegitimateContentThatHappensToStartWithSure() {
        // A real dictation could genuinely start with "Sure," as an
        // ordinary word — must not be mistaken for the artifact.
        let legit = "Sure, I'll take care of that tomorrow."
        #expect(PolishPromptBuilder.stripLeakedPreamble(legit) == legit)
    }

    @Test func doesNotStripLegitimateContentMentioningAMarkerWordMidSentence() {
        let legit = "I need to update the rewritten document later today."
        #expect(PolishPromptBuilder.stripLeakedPreamble(legit) == legit)
    }

    @Test func doesNotStripAnEarlyColonThatIsNotAPreamble() {
        // Contains a marker word ("revised") and an early colon, but real
        // content immediately follows the colon on the same line rather
        // than a blank-line-separated preamble — must not match.
        let legit = "Please send the revised proposal: I'll review it tonight.\n\nActually let's talk tomorrow instead."
        #expect(PolishPromptBuilder.stripLeakedPreamble(legit) == legit)
    }
}
