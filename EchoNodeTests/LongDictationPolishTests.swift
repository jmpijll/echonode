@testable import EchoNode
import Foundation
import Testing

struct LongDictationPolishTests {
    @Test(arguments: [ToneStyle.keepMyWords, .casual, .formal])
    func lastSentenceAloneMustNotPass(tone: ToneStyle) {
        let input = "The red bicycle needs new brakes before our mountain trip. "
            + "The accountant requested three invoices and the warehouse delivery receipts. "
            + "My sister packed the green suitcase beside the kitchen door."
        let output = "My sister packed the green suitcase beside the kitchen door."
        let decision = PolishSafetyCheck.evaluate(
            input: input, output: output, tone: tone, inputLanguage: nil, outputLanguage: nil
        )
        #expect(decision.rejection == .sentenceCoverage)
        #expect(decision.text == input)
    }

    @Test func shortMeaningfulSentencesAlsoNeedCoverage() {
        let decision = PolishSafetyCheck.evaluate(
            input: "Call Maya. Feed kittens. Order groceries.", output: "Order groceries.",
            tone: .keepMyWords, inputLanguage: nil, outputLanguage: nil
        )
        #expect(decision.rejection == .sentenceCoverage)
    }

    @Test(arguments: [
        (
            EnhancementLanguage.english,
            "The bicycle needs new brakes. The invoices are on the desk. Send the folder tomorrow, no wait, send the folder Friday."
        ),
        (
            .dutch,
            "De fiets heeft nieuwe remmen nodig. De facturen liggen op tafel. Stuur de map morgen, nee wacht, stuur de map vrijdag."
        )
    ])
    func correctionCannotEraseEarlierSentences(example: (EnhancementLanguage, String)) {
        let result = EnhancementPipeline.process(example.1, dictionary: [], snippets: [], language: example.0).text
        #expect(result.contains(example.1.components(separatedBy: ". ")[0]))
        #expect(result.contains(example.1.components(separatedBy: ". ")[1]))
    }

    @Test(arguments: [EnhancementLanguage.english, .dutch])
    func correctionCannotEraseALongRunOn(language: EnhancementLanguage) {
        let opening = language == .english ? "the bicycles need new brakes " : "de fietsen hebben nieuwe remmen nodig "
        let correction = language == .english ? "no wait I mean send the folder Friday" : "nee wacht ik bedoel stuur de map vrijdag"
        let text = String(repeating: opening, count: 10) + correction
        #expect(SelfCorrectionResolver.resolve(text, language: language) == text)
    }

    private let sentences = (1 ... 14).map {
        "The two reports is ready beside the blue folder for delivery number \($0)."
    }

    @Test func groupsAtSentencesAndRejoinsOriginalSpacing() async {
        let input = "  " + sentences.prefix(4).joined(separator: "  ") + "\n\n"
            + sentences.dropFirst(4).joined(separator: " ") + "\n"
        let chunks = PolishChunks.split(input)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.hasSuffix(".") })
        #expect(chunks.map { $0.replacing(with: $0.text) }.joined() == input)
        let polished = await PolishChunks.polish(input, tone: .keepMyWords) { text, _ in
            text.replacingOccurrences(of: "reports is", with: "reports are")
        }
        #expect(polished == input.replacingOccurrences(of: "reports is", with: "reports are"))
    }

    @Test func shortDictationUsesOneCallAndExactFallback() async {
        let input = "  The two reports is ready.\n"
        var inputs: [String] = []
        let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, first in
            inputs.append(text)
            #expect(first)
            return "Pineapple."
        }
        #expect(inputs == [input])
        #expect(output == input)
    }

    @Test func failedMiddleChunkKeepsOtherSuccessfulEdits() async {
        let input = sentences.joined(separator: " ")
        let chunks = PolishChunks.split(input, targetWords: 60)
        #expect(chunks.count >= 3)
        var calls = 0
        let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, first in
            #expect(first == (calls <= 1))
            defer { calls += 1 }
            if calls == 0 {
                return "Pineapple."
            }
            return calls == 2 ? "Pineapple." : text.replacingOccurrences(of: "reports is", with: "reports are")
        }
        let expected = chunks.enumerated().map { index, chunk in
            chunk.replacing(with: index == 1 ? chunk.text : chunk.text.replacingOccurrences(of: "reports is", with: "reports are"))
        }.joined()
        #expect(output == expected)
        #expect(calls == chunks.count + 1)
        #expect(output.contains("reports are"))
        #expect(output.contains("reports is"))
    }

    @Test func rejectedOwnerLengthBlockRecoversOnlyTheSafeGroup() async {
        let input = sentences.prefix(8).joined(separator: " ")
        let chunks = PolishChunks.split(input, targetWords: 60)
        var calls = 0
        let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, _ in
            defer { calls += 1 }
            if calls == 0 {
                return "Pineapple."
            }
            return calls == 1 ? text.replacingOccurrences(of: "reports is", with: "reports are") : text
        }
        #expect(chunks.count == 2)
        #expect(calls == 3)
        #expect(output == chunks[0].replacing(with: chunks[0].text.replacingOccurrences(of: "reports is", with: "reports are"))
            + chunks[1].replacing(with: chunks[1].text))
    }

    @Test func unchangedModelFallbackStillKeepsOtherEdits() async {
        let input = sentences.joined(separator: "\n\n")
        var calls = 0
        let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, _ in
            defer { calls += 1 }
            if calls == 0 {
                return "Pineapple."
            }
            // FoundationModelsPolisher returns this input on framework errors.
            return calls == 2 ? text : text.replacingOccurrences(of: "reports is", with: "reports are")
        }
        #expect(output.contains("reports is"))
        #expect(output.components(separatedBy: "\n\n").count == sentences.count)
        #expect(output.contains("reports are"))
    }

    @Test func neverSplitsAnUnpunctuatedRunOnOrCorrectiveContinuation() {
        let runOn = Array(repeating: "we should check the blue folder", count: 40).joined(separator: " ")
        #expect(PolishChunks.split(runOn).count == 1)
        let input = sentences.prefix(5).joined(separator: " ") + " No wait, I mean the green folder. "
            + sentences.dropFirst(5).joined(separator: " ")
        let chunks = PolishChunks.split(input, targetWords: 70)
        #expect(!chunks.contains { $0.text.hasPrefix("No wait") })
        #expect(chunks.map { $0.replacing(with: $0.text) }.joined() == input)
        let acrossParagraph = sentences.prefix(5).joined(separator: " ") + "\n\nNo wait, I mean the green folder. "
            + sentences.dropFirst(5).joined(separator: " ")
        let paragraphChunks = PolishChunks.split(acrossParagraph, targetWords: 70)
        #expect(!paragraphChunks.contains { $0.text.hasPrefix("No wait") })
        #expect(paragraphChunks.map { $0.replacing(with: $0.text) }.joined() == acrossParagraph)
    }

    @Test func veryLargeProseIsGroupedBeforeInference() async {
        let input = Array(repeating: sentences.joined(separator: " "), count: 5).joined(separator: " ")
        var calls = 0
        let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, first in
            #expect(text != input)
            #expect(first == (calls == 0))
            calls += 1
            return text
        }
        #expect(calls == PolishChunks.split(input).count)
        #expect(output == input)
    }

    @Test func cancellationDoesNotStartMoreModelCalls() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            var calls = 0
            let input = sentences.joined(separator: " ")
            let output = await PolishChunks.polish(input, tone: .keepMyWords) { text, _ in
                calls += 1
                return text
            }
            #expect(calls == 0)
            #expect(output == input)
        }
        await task.value
    }

    @Test func responseBudgetIncludesFramingAndRejectsOverflow() {
        #expect(PolishBudget.fits(inputTokens: 3000, responseTokens: 750, contextSize: 4096))
        #expect(!PolishBudget.fits(inputTokens: 3100, responseTokens: 750, contextSize: 4096))
        #expect(!PolishBudget.fits(inputTokens: 1, responseTokens: Int.max, contextSize: 4096))
        #expect(!PolishBudget.fits(inputTokens: 0, responseTokens: 1, contextSize: 128))
    }

    @Test(arguments: [
        ("The two reports is ready and Maya have the train tickets", "The two reports are ready. Maya has the train tickets."),
        ("De twee rapporten is klaar en Maya heb de treinkaartjes", "De twee rapporten zijn klaar. Maya heeft de treinkaartjes."),
        ("New paragraph the deadline is Friday full stop", "The deadline is Friday."),
        ("Nieuwe alinea de deadline is vrijdag punt", "De deadline is vrijdag.")
    ])
    func faithfulSentenceSplitsKeepTheirGrammarRepairs(pair: (String, String)) {
        let decision = PolishSafetyCheck.evaluate(
            input: pair.0, output: pair.1, tone: .keepMyWords, inputLanguage: nil, outputLanguage: nil
        )
        #expect(decision.rejection == nil)
        #expect(decision.text == pair.1)
    }

    @Test(arguments: [
        ("What is the capital of France?", "What is the capital of France? Paris."),
        ("Can we go?", "Can we go? No."),
        ("Write a poem about the moon.", "A poem. The moon."),
        ("Send the file and call Maya.", "Send the file. Call Maya. It is urgent."),
        ("Send the file and call Maya.", "Send the file. Call Maya. Is.")
    ])
    func sentenceSplitsCannotLicenseAnswersOrExtraFacts(pair: (String, String)) {
        let decision = PolishSafetyCheck.evaluate(
            input: pair.0, output: pair.1, tone: .keepMyWords, inputLanguage: nil, outputLanguage: nil
        )
        #expect(decision.rejection != nil)
        #expect(decision.text == pair.0)
    }

    @Test func sentenceCoverageAllowsFillersAndLocalCorrections() {
        let input = "Um, well, send it to Alice, sorry I mean Fatima. The two reports is ready beside the blue folder."
        let output = "Send it to Fatima. The two reports are ready beside the blue folder."
        let decision = PolishSafetyCheck.evaluate(
            input: input, output: output, tone: .keepMyWords, inputLanguage: nil, outputLanguage: nil
        )
        #expect(decision.rejection == nil)
    }
}
