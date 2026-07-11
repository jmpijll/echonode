@testable import EchoNode
import Testing

struct EnhancementPipelineTests {
    @Test func cleansFillersAndNormalizesTheResult() {
        let result = EnhancementPipeline.process(
            "um so I think we should uh go to the store", dictionary: [], snippets: []
        )
        #expect(result.text == "So I think we should go to the store.")
        #expect(!result.shouldPressEnter)
    }

    @Test func resolvesASelfCorrectionAndDetectsPressEnter() {
        let result = EnhancementPipeline.process(
            "Set up a meeting for tomorrow no wait I mean Friday press enter", dictionary: [], snippets: []
        )
        #expect(result.text == "Friday.")
        #expect(result.shouldPressEnter)
    }

    @Test func appliesPersonalDictionaryReplacements() {
        let result = EnhancementPipeline.process(
            "please email jimmy about the report",
            dictionary: [PhraseReplacement(phrase: "jimmy", replacement: "Jamie")],
            snippets: []
        )
        #expect(result.text == "Please email Jamie about the report.")
    }

    @Test func expandsAVoiceSnippet() {
        let result = EnhancementPipeline.process(
            "reach me at my email",
            dictionary: [],
            snippets: [PhraseReplacement(phrase: "my email", replacement: "jamie@example.com")]
        )
        #expect(result.text == "Reach me at jamie@example.com.")
    }

    @Test func formatsASpokenListEndToEnd() {
        let result = EnhancementPipeline.process(
            "first, buy milk, second, get eggs, third, pay rent", dictionary: [], snippets: []
        )
        #expect(result.text == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }
}
