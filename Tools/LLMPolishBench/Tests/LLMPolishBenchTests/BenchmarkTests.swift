import Foundation
@testable import LLMPolishBench
import Testing

@Test func unsafeResponsesFallBackToExactRules() {
    let input = "Waar is het station?"
    for output in ["The station is nearby.", "Het station is daar.", ""] {
        let decision = PolishSafetyCheck.check(input: input, output: output, tone: .keepMyWords)
        #expect(decision.rejection != nil)
        #expect(decision.text == input)
    }
}

@Test func legitimateGrammarEditIsDelivered() {
    let decision = PolishSafetyCheck.check(
        input: "We was waiting outside the station.", output: "We were waiting outside the station.", tone: .keepMyWords
    )
    #expect(decision.rejection == nil)
    #expect(decision.text == "We were waiting outside the station.")
}

@Test func responseCleanupRetainsFallbackAndLiteralQuestion() {
    #expect(cleanedResponse("  ", input: "Question?") == "Question?")
    #expect(cleanedResponse("**Where is the station?**", input: "Question?") == "Where is the station?")
}

@Test func autoLanguageComesFromText() {
    let text = "Ik wil de vergadering morgen naar de middag verplaatsen."
    let detected = TranscriptLanguageDetector.detect(text)
    #expect(detected == "nl")
    let hint = PolishPromptBuilder.languageHint(selected: .init(isoCode: nil), detectedCode: detected)
    #expect(hint?.isCertain == false)
    #expect(EnhancementLanguage.resolve(selected: .init(isoCode: nil), detectedCode: detected) == .dutch)
}

@Test func werKeepsAccentsAndCountsLostWords() {
    #expect(WER.compute(reference: "CAFÉS", hypothesis: "cafés") == 0)
    #expect(WER.compute(reference: "one two three four", hypothesis: "one two") == 0.5)
    #expect(WER.compute(reference: "café", hypothesis: "cafe") == 1)
}
