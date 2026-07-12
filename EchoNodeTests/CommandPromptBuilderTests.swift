@testable import EchoNode
import Testing

struct CommandPromptBuilderTests {
    @Test func nilSelectionGeneratesInline() {
        let prompt = CommandPromptBuilder.prompt(instruction: "write a haiku about dictation", selectedText: nil)
        #expect(prompt.contains("Generate text"))
        #expect(prompt.contains("write a haiku about dictation"))
    }

    @Test func emptySelectionGeneratesInline() {
        let prompt = CommandPromptBuilder.prompt(instruction: "write a haiku", selectedText: "")
        #expect(prompt.contains("Generate text"))
    }

    @Test func nonEmptySelectionRewrites() {
        let prompt = CommandPromptBuilder.prompt(instruction: "make this more concise", selectedText: "This is a very long sentence.")
        #expect(prompt.contains("Rewrite the selected text"))
        #expect(prompt.contains("This is a very long sentence."))
        #expect(prompt.contains("make this more concise"))
    }

    @Test func instructionsAskForResultOnlyNoPreamble() {
        let instructions = CommandPromptBuilder.instructions()
        #expect(instructions.contains("Output only the resulting text"))
    }
}
