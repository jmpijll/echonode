import Foundation
import HarnessGate
import Testing

private let gateEngines = ["Parakeet", "Whisper", "Apple Speech", "Nemotron", "Apple Speech (Streaming)"]
private let gateLanguages = ["en", "nl", "de", "fr", "es"]

private func baseline(wer: Double = 0.1) -> Baseline {
    var aggregates: [String: Double] = [:]
    for engine in gateEngines {
        for language in gateLanguages {
            aggregates["\(engine)|\(language)|clean"] = wer
        }
    }
    return Baseline(aggregates: aggregates)
}

private func cleanItems() -> [GateItem] {
    gateLanguages.map { GateItem(id: "clean-\($0)", language: $0, profile: "clean") }
}

private func cleanResults(wer: Double = 0.1) -> [GateResult] {
    cleanItems().flatMap { item in
        gateEngines.map { GateResult(engine: $0, item: item, wer: wer) }
    }
}

private func evaluate(
    _ baseline: Baseline?, results: [GateResult], items: [GateItem] = cleanItems()
) -> GateOutcome {
    RegressionGate.evaluate(baseline: baseline, expectedItems: items, expectedProfiles: ["clean"], results: results)
}

@Test func missingBaselineFailsClosed() {
    let outcome = evaluate(nil, results: cleanResults())
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("baseline.json") })
    #expect(outcome.comparedCells == 0)
}

@Test func emptyRunFailsClosed() {
    let outcome = evaluate(baseline(), results: [])
    #expect(!outcome.passed)
    #expect(outcome.expectedCells == 25)
    #expect(outcome.comparedCells == 0)
    #expect(outcome.succeededItems == 0)
}

@Test func missingWhisperColumnFailsClosed() {
    let results = cleanResults().filter { $0.engine != "Whisper" }
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 20)
    #expect(outcome.failures.contains { $0.contains("Whisper|en|clean") })
}

@Test func oneErroredItemFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: 1.0, error: "decoder exploded")
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("recognition failed") })
    #expect(outcome.succeededItems == items.count - 1)
}

@Test func truncatedCorpusFailsClosed() {
    let results = cleanResults().filter { $0.item.id != "clean-en" }
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 20)
    #expect(outcome.succeededItems == 4)
    #expect(outcome.failures.contains { $0.contains("truncated run") })
}

@Test func werRegressionFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: 0.2)
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 25)
    #expect(outcome.failures.contains { $0.contains("Parakeet|en|clean") })
}

@Test func unchangedCleanSubsetPassesWithRealCellCount() {
    let outcome = evaluate(baseline(), results: cleanResults())
    #expect(outcome.passed)
    #expect(outcome.failures.isEmpty)
    #expect(outcome.expectedCells == 25)
    #expect(outcome.comparedCells == 25)
    #expect(outcome.expectedItems == 5)
    #expect(outcome.succeededItems == 5)
    #expect(outcome.comparedResults == 25)
    #expect(outcome.expectedEngines.count == 5)
}

@Test func checkedInBaselineExposesThe25CleanCellsRegressionModeRuns() throws {
    let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let data = try Data(contentsOf: packageRoot.appendingPathComponent("baseline.json"))
    let baseline = try JSONDecoder().decode(Baseline.self, from: data)

    #expect(baseline.schema == Baseline.currentSchema)
    #expect(baseline.aggregates.count == 175)
    let cleanCells = baseline.aggregates.keys.filter { $0.hasSuffix("|clean") }
    #expect(cleanCells.count == 25)
    let engines = Set(cleanCells.map { $0.split(separator: "|")[0] })
    let languages = Set(cleanCells.map { $0.split(separator: "|")[1] })
    #expect(engines.count == 5)
    #expect(languages.count == 5)
}
