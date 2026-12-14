@testable import EchoNode
import Testing

struct EnhancementPipelineTests {
    @Test func cleansFillersAndNormalizesTheResult() {
        let result = EnhancementPipeline.process(
            "um so I think we should uh go to the store", dictionary: [], snippets: [], language: .english
        )
        #expect(result.text == "So I think we should go to the store.")
        #expect(!result.shouldPressEnter)
    }

    @Test func resolvesASelfCorrectionAndDetectsPressEnter() {
        let result = EnhancementPipeline.process(
            "Set up a meeting for tomorrow no wait I mean Friday press enter", dictionary: [], snippets: [], language: .english
        )
        #expect(result.text == "Friday.")
        #expect(result.shouldPressEnter)
    }

    @Test func appliesPersonalDictionaryReplacements() {
        let result = EnhancementPipeline.process(
            "please email jimmy about the report",
            dictionary: [PhraseReplacement(phrase: "jimmy", replacement: "Jamie")],
            snippets: [],
            language: .english
        )
        #expect(result.text == "Please email Jamie about the report.")
    }

    @Test func expandsAVoiceSnippet() {
        let result = EnhancementPipeline.process(
            "reach me at my email",
            dictionary: [],
            snippets: [PhraseReplacement(phrase: "my email", replacement: "jamie@example.com")],
            language: .english
        )
        #expect(result.text == "Reach me at jamie@example.com.")
    }

    /// M12: a dictation that's *only* the snippet cue must not corrupt the
    /// expanded address with sentence-casing/a trailing period.
    @Test func aBareSnippetCueExpandsWithoutCorruption() {
        let result = EnhancementPipeline.process(
            "my email",
            dictionary: [],
            snippets: [PhraseReplacement(phrase: "my email", replacement: "jamie@example.com")],
            language: .english
        )
        #expect(result.text == "jamie@example.com")
    }

    /// A dot-prefixed term is a token, not leading stray punctuation: the
    /// dictionary entry must be able to produce a bare ".NET" untouched.
    @Test func aBareDotPrefixedDictionaryTermIsNotMangled() {
        let result = EnhancementPipeline.process(
            ".net",
            dictionary: [PhraseReplacement(phrase: ".net", replacement: ".NET")],
            snippets: [],
            language: .english
        )
        #expect(result.text == ".NET")
    }

    /// Detached stray punctuation in front of a dot-prefixed token must be
    /// removed before spaces before punctuation collapse; otherwise
    /// ". .net" fuses into "..net" and survives as junk.
    @Test func detachedStrayPunctuationBeforeADotTermIsStrippedFirst() {
        let result = EnhancementPipeline.process(
            ". .net",
            dictionary: [PhraseReplacement(phrase: ".net", replacement: ".NET")],
            snippets: [],
            language: .english
        )
        #expect(result.text == ".NET")
    }

    @Test func detachedStrayPunctuationBeforeARelativePathSnippetIsStrippedFirst() {
        let result = EnhancementPipeline.process(
            ". run script",
            dictionary: [],
            snippets: [PhraseReplacement(phrase: "run script", replacement: "./script")],
            language: .english
        )
        #expect(result.text == "./script")
    }

    @Test func aDotPrefixedSnippetExpansionKeepsItsRelativePath() {
        let result = EnhancementPipeline.process(
            "run script",
            dictionary: [],
            snippets: [PhraseReplacement(phrase: "run script", replacement: "./script")],
            language: .english
        )
        #expect(result.text == "./script")
    }

    @Test func formatsASpokenListEndToEnd() {
        let result = EnhancementPipeline.process(
            "first, buy milk, second, get eggs, third, pay rent", dictionary: [], snippets: [], language: .english
        )
        #expect(result.text == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }

    // MARK: - Dutch, end to end (M12)

    @Test func cleansDutchFillersAndSelfCorrectionsEndToEnd() {
        let result = EnhancementPipeline.process(
            "eh ik denk dat we nee wacht ik bedoel morgen moeten gaan", dictionary: [], snippets: [], language: .dutch
        )
        #expect(result.text == "Morgen moeten gaan.")
    }

    @Test func detectsBareDutchEnterEndToEnd() {
        let result = EnhancementPipeline.process(
            "Ik wil graag eten. Enter. Ik wil graag drinken.", dictionary: [], snippets: [], language: .dutch
        )
        #expect(result.shouldPressEnter)
        #expect(result.text == "Ik wil graag eten. Ik wil graag drinken.")
    }

    @Test func formatsADutchSpokenListEndToEnd() {
        let result = EnhancementPipeline.process(
            "eerst, koop melk, tweede, koop eieren", dictionary: [], snippets: [], language: .dutch
        )
        #expect(result.text == "1. Koop melk\n2. Koop eieren")
    }

    // MARK: - isCodeContext (M24)

    @Test func codeContextSkipsAutoCapitalizeAndTerminalPunctuation() {
        let result = EnhancementPipeline.process(
            "user name", dictionary: [], snippets: [], language: .english, isCodeContext: true
        )
        #expect(result.text == "user name")
    }

    @Test func codeContextDefaultsToOffForExistingCallers() {
        let result = EnhancementPipeline.process(
            "user name", dictionary: [], snippets: [], language: .english
        )
        #expect(result.text == "User name.")
    }

    @Test func codeContextStillRemovesFillersAndAppliesDictionaryReplacements() {
        let result = EnhancementPipeline.process(
            "um get jimmy name",
            dictionary: [PhraseReplacement(phrase: "jimmy", replacement: "user")],
            snippets: [],
            language: .english,
            isCodeContext: true
        )
        #expect(result.text == "get user name")
    }
}
