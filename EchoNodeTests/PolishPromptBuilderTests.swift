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

    // MARK: - instructions

    @Test func instructionsEmbedToneAndIntensityDescriptions() {
        let instructions = PolishPromptBuilder.instructions(intensity: .aggressive, tone: .excited)
        #expect(instructions.contains(ToneStyle.excited.promptDescription))
        #expect(instructions.contains(CleanupIntensity.aggressive.promptDescription))
    }

    @Test func instructionsAskToPreserveListFormatting() {
        // M5's ListFormatter output shouldn't get "helpfully" reformatted or
        // renumbered away by the polish pass.
        let instructions = PolishPromptBuilder.instructions(intensity: .standard, tone: .casual)
        #expect(instructions.localizedCaseInsensitiveContains("list"))
    }

    // MARK: - prompt

    @Test func promptIsJustTheTextWithoutContext() {
        #expect(PolishPromptBuilder.prompt(text: "hello world", context: nil) == "hello world")
    }

    @Test func promptIsJustTheTextWithEmptyContext() {
        #expect(PolishPromptBuilder.prompt(text: "hello world", context: "") == "hello world")
    }

    @Test func promptEmbedsBothContextAndText() {
        let prompt = PolishPromptBuilder.prompt(text: "new sentence", context: "previous text")
        #expect(prompt.contains("previous text"))
        #expect(prompt.contains("new sentence"))
    }
}
