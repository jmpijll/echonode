@testable import EchoNode
import Foundation
import Testing

@MainActor struct RecordingPolishTests {
    private let first = "The blue bicycle needs new brakes before our long mountain trip next Friday morning."
    private let second = "The two reports is ready beside the green folder for delivery to our accountant tomorrow."
    private let third = "My sister packed the red suitcase beside the kitchen door before the taxi arrived."
    private let configuration = PolishPromptBuilder.Configuration(
        intensity: .light, tone: .keepMyWords, languageHint: .init(text: "English", isCertain: false), standingInstruction: ""
    )

    @Test func completedProseIsPolishedWhileRecordingAndOnlyTheTailRemains() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        let input = first + " " + second + " " + third
        cache.offer(input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let before = await model.inputs
        #expect(before == [first, second])
        let output = await cache.finish(input, context: nil, configuration: configuration)
        #expect(await model.inputs == [first, second, third])
        #expect(output == input.replacingOccurrences(of: "reports is", with: "reports are"))
    }

    @Test func anUnchangedTailCanFinishDuringANaturalPauseBeforeRelease() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        cache.offer(first, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        #expect(await model.inputs.isEmpty)
        cache.offer(first, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        #expect(await model.inputs == [first])
        cache.offer(first, configuration: configuration, fieldContext: nil)
        #expect(await cache.finish(first, context: nil, configuration: configuration) == first)
        #expect(await model.inputs == [first])
    }

    @Test func changingAnEarlierSentenceCannotReuseItsOldPolishOrLoseContent() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        let initial = first + " " + second + " " + third
        cache.offer(initial, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let corrected = initial.replacingOccurrences(of: "blue bicycle", with: "orange bicycle")
        let output = await cache.finish(corrected, context: nil, configuration: configuration)
        #expect(output.contains("orange bicycle"))
        #expect(!output.contains("blue bicycle"))
        #expect(output.contains("red suitcase"))
        #expect(await model.inputs.filter { $0.contains("green folder") }.count == 1)
    }

    @Test func changedContextRegeneratesOnlyTheFirstGroup() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        let input = first + " " + second + " " + third
        var reads = 0
        cache.offer(input, configuration: configuration) {
            reads += 1
            return "Original field"
        }
        await cache.waitForPendingWork()
        #expect(reads == 1)
        _ = await cache.finish(input, context: "Changed field", configuration: configuration)
        #expect(await model.contexts == ["Original field", nil, "Changed field", nil])
        #expect(await model.inputs.filter { $0 == second }.count == 1)
    }

    @Test func changingIntensityCannotReuseEditsFromThePreviousConfiguration() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        let input = first + " " + second + " " + third
        cache.offer(input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let changed = PolishPromptBuilder.Configuration(
            intensity: .standard, tone: .keepMyWords, languageHint: configuration.languageHint, standingInstruction: ""
        )
        _ = await cache.finish(input, context: nil, configuration: changed)
        // With no matching preparation, retain the ordinary whole-block path.
        #expect(await model.inputs.last == input)
    }

    @Test func coverageFailureInACachedGroupKeepsAllSentences() async {
        let model = RecordingPolishModel(answer: "Pineapple.")
        let cache = RecordingPolish(polisher: model)
        let input = first + " " + second + " " + third
        cache.offer(input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let output = await cache.finish(input, context: nil, configuration: configuration)
        #expect(output == input)
        // Independent groups already passed their fallback: no full re-polish.
        #expect(await model.inputs.count == 3)
    }

    @Test(arguments: RecordedPolishFailures.apple)
    func recordedCoverageFailuresKeepEveryGroupWithoutAFullReplay(failure: RecordedPolishFailure) async {
        let model = RecordingPolishModel(answer: failure.output)
        let cache = RecordingPolish(polisher: model)
        cache.offer(failure.input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let output = await cache.finish(failure.input, context: nil, configuration: configuration)
        #expect(output == failure.input)
        #expect(await model.inputs.allSatisfy { $0 != failure.input })
    }

    @Test func anIndivisibleRunOnNeverGetsCutAtAnArbitraryWord() async {
        let input = String(repeating: "the blue bicycle needs new brakes before the trip ", count: 12)
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        cache.offer(input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        #expect(await model.inputs.isEmpty)
        #expect(await cache.finish(input, context: nil, configuration: configuration) == input)
        #expect(await model.inputs == [input])
    }

    @Test func shortGroupsUseTheDocumentsUnchangedEditAllowanceWithoutAnotherGeneration() async {
        let original = "Cuomo, 53, werd eerder dit jaar ingewuldigd als gouverneur en onderteekde de afgelopen maand "
            + "een wet die huwelijken tussen mensen van hetzelfde geslacht legaliseerd."
        let corrected = "Cuomo, 53, werd eerder dit jaar ingewijd als gouverneur en ondertekende de afgelopen maand "
            + "een wet die huwelijken tussen mensen van hetzelfde geslacht legaliseerde."
        #expect(PolishSafetyCheck.check(input: original, output: corrected, tone: .keepMyWords).rejection == .newContent)
        let model = RecordingPolishModel(responses: [original: corrected])
        let cache = RecordingPolish(polisher: model)
        let input = original + " " + first + " " + second + " " + third
        cache.offer(input, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        let calls = await model.inputs.count
        let output = await cache.finish(input, context: nil, configuration: configuration)
        #expect(output.contains(corrected))
        #expect(output.contains(third))
        #expect(await model.inputs.count == calls + 1)
        #expect(PolishSafetyCheck.check(input: input, output: output, tone: .keepMyWords).rejection == nil)
    }

    @Test func cancellationStopsQueuedWorkAndRejectsLateOffers() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        cache.offer(first + " " + second + " " + third, configuration: configuration, fieldContext: nil)
        cache.cancel()
        await cache.waitForPendingWork()
        cache.offer(first + " " + second, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        #expect(await cache.finish(first, context: nil, configuration: configuration) == first)
        #expect(await model.inputs.isEmpty)
    }

    /// `PolishChunks` retries a rejected group as independent recovery
    /// sub-chunks. Only the first one may see the target field's context; the
    /// others belong to another segment of the dictation.
    @Test func fieldContextBelongsToTheFirstGroupOnly() {
        #expect(RecordingPolish.groupContext("Original field", isFirst: true) == "Original field")
        #expect(RecordingPolish.groupContext("Original field", isFirst: false) == nil)
        #expect(RecordingPolish.groupContext(nil, isFirst: true) == nil)
    }

    /// A group larger than `PolishChunks`' recovery threshold whose first
    /// answer is rejected is retried as independent recovery sub-chunks. Only
    /// the first of those may see the field context.
    @Test func recoverySubChunksDoNotInheritTheFieldContext() async {
        let model = RecordingPolishModel(answer: "Pineapple.")
        // A larger prepared group keeps the whole text in one `offer` chunk,
        // so `PolishChunks` itself performs the recovery split.
        let cache = RecordingPolish(polisher: model, chunkTargetWords: 1000)
        let input = [first, second, third, first, second, third].joined(separator: " ")
        cache.offer(input, configuration: configuration) { "Original field" }
        await cache.waitForPendingWork()
        cache.offer(input, configuration: configuration) { "Original field" }
        await cache.waitForPendingWork()

        let contexts = await model.contexts
        #expect(contexts.count > 2)
        // The whole-group attempt and the first recovery sub-chunk.
        #expect(contexts.prefix(2).allSatisfy { $0 == "Original field" })
        #expect(contexts.dropFirst(2).allSatisfy { $0 == nil })
    }

    @Test func aShortDictationRetainsTheOriginalSingleCall() async {
        let model = RecordingPolishModel()
        let cache = RecordingPolish(polisher: model)
        cache.offer(first, configuration: configuration, fieldContext: nil)
        await cache.waitForPendingWork()
        #expect(await model.inputs.isEmpty)
        #expect(await cache.finish(first, context: nil, configuration: configuration) == first)
        #expect(await model.inputs == [first])
    }
}

private actor RecordingPolishModel: DictationPolishing {
    nonisolated var isAvailable: Bool {
        true
    }

    private(set) var inputs: [String] = []
    private(set) var contexts: [String?] = []
    let answer: String?
    let responses: [String: String]

    init(answer: String? = nil, responses: [String: String] = [:]) {
        self.answer = answer
        self.responses = responses
    }

    func polish(_ text: String, context: String?, configuration _: PolishPromptBuilder.Configuration) async -> String {
        inputs.append(text)
        contexts.append(context)
        return responses[text] ?? answer ?? text.replacingOccurrences(of: "reports is", with: "reports are")
    }
}
