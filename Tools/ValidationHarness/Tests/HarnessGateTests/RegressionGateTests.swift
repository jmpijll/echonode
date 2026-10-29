import Foundation
import HarnessGate
import Testing

private let gateEngines = ["Parakeet", "Parakeet Ultra", "Whisper", "Apple Speech", "Nemotron", "Apple Speech (Streaming)"]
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
    _ baseline: Baseline?,
    results: [GateResult],
    items: [GateItem] = cleanItems(),
    constructed: [GateItem]? = nil,
    engines: [String] = gateEngines,
    languages: [String] = gateLanguages,
    engineErrors: [String: String] = [:]
) -> GateOutcome {
    RegressionGate.evaluate(
        baseline: baseline,
        expectedEngines: engines,
        expectedLanguages: languages,
        engineErrors: engineErrors,
        expectedItems: items,
        constructedItems: constructed ?? items,
        expectedProfiles: ["clean"],
        results: results
    )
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
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 0)
    #expect(outcome.succeededItems == 0)
}

@Test func missingWhisperColumnFailsClosed() {
    let results = cleanResults().filter { $0.engine != "Whisper" }
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 25)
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
    #expect(outcome.comparedCells == 24)
    #expect(outcome.succeededItems == 4)
    #expect(outcome.failures.contains { $0.contains("truncated run") })
}

@Test func werRegressionFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: 0.2)
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 30)
    #expect(outcome.failures.contains { $0.contains("Parakeet|en|clean") })
}

@Test func unchangedCleanSubsetPassesWithRealCellCount() {
    let outcome = evaluate(baseline(), results: cleanResults())
    #expect(outcome.passed)
    #expect(outcome.failures.isEmpty)
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 30)
    #expect(outcome.expectedItems == 5)
    #expect(outcome.succeededItems == 5)
    #expect(outcome.comparedResults == 30)
    #expect(outcome.expectedEngines.count == 6)
}

// MARK: - Invalid measurements

@Test func nonFiniteResultFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: .nan)
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("Parakeet") && $0.contains("not a valid measurement") })
    #expect(outcome.comparedCells == 29)
    #expect(outcome.succeededItems == 4)
}

@Test func infiniteResultFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: .infinity)
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("not a valid measurement") })
    #expect(outcome.comparedCells == 29)
}

@Test func negativeResultFailsClosed() {
    let items = cleanItems()
    var results = cleanResults()
    results[0] = GateResult(engine: "Parakeet", item: items[0], wer: -0.5)
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("not a valid measurement") })
    #expect(outcome.comparedCells == 29)
}

@Test func nonFiniteBaselineValueFailsClosed() {
    var stored = baseline()
    stored.aggregates["Parakeet|en|clean"] = .nan
    let outcome = evaluate(stored, results: cleanResults())
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("baseline cell Parakeet|en|clean") })
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 29)
}

@Test func negativeBaselineValueFailsClosed() {
    var stored = baseline()
    stored.aggregates["Parakeet|en|clean"] = -0.2
    let outcome = evaluate(stored, results: cleanResults())
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("baseline cell Parakeet|en|clean") })
    #expect(outcome.comparedCells == 29)
}

// MARK: - Coverage comes from the run, not the baseline

@Test func truncatedBaselineMissingEngineFailsClosed() {
    var stored = baseline()
    for key in stored.aggregates.keys where key.hasPrefix("Whisper|") {
        stored.aggregates[key] = nil
    }
    // The probe that used to pass: drop the engine from the baseline *and* the run.
    let results = cleanResults().filter { $0.engine != "Whisper" }
    let outcome = evaluate(stored, results: results)
    #expect(!outcome.passed)
    #expect(outcome.expectedEngines.count == 6)
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 25)
    #expect(outcome.failures.contains { $0.contains("baseline is missing Whisper|en|clean") })
}

@Test func truncatedBaselineMissingCellFailsClosed() {
    var stored = baseline()
    stored.aggregates["Nemotron|de|clean"] = nil
    let outcome = evaluate(stored, results: cleanResults())
    #expect(!outcome.passed)
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 29)
    #expect(outcome.failures.contains { $0.contains("baseline is missing Nemotron|de|clean") })
}

@Test func engineLoadFailureFailsClosed() {
    let results = cleanResults().filter { $0.engine != "Whisper" }
    let outcome = evaluate(baseline(), results: results, engineErrors: ["Whisper": "model file missing"])
    #expect(!outcome.passed)
    #expect(outcome.comparedCells == 25)
    #expect(outcome.failures.contains { $0.contains("Whisper") && $0.contains("failed to load") })
    // The load failure is the reason; do not also report five "skipped input" lines.
    #expect(!outcome.failures.contains { $0.contains("no result from") })
}

@Test func missingExpectedEngineColumnFailsClosed() {
    var stored = baseline()
    for key in stored.aggregates.keys where key.hasPrefix("Nemotron|") {
        stored.aggregates[key] = nil
    }
    let outcome = evaluate(stored, results: cleanResults())
    #expect(!outcome.passed)
    #expect(outcome.expectedEngines == gateEngines.sorted())
    #expect(outcome.comparedCells == 25)
}

// MARK: - Truncated task list, not just truncated results

@Test func truncatedTasksAndResultsFailClosed() {
    // The reviewer's probe: drop Dutch from the constructed tasks and the
    // results but keep the canonical expectation. Coverage must not shrink.
    let canonical = cleanItems()
    let truncated = canonical.filter { $0.language != "nl" }
    let results = cleanResults().filter { $0.item.language != "nl" }
    let outcome = evaluate(baseline(), results: results, items: canonical, constructed: truncated)
    #expect(!outcome.passed)
    #expect(outcome.expectedCells == 30)
    #expect(outcome.comparedCells == 24)
    #expect(outcome.expectedItems == 5)
    #expect(outcome.failures.contains { $0.contains("clean-nl") && $0.contains("built no task") })
}

@Test func truncatedTasksAndResultsWithTruncatedBaselineFailClosed() {
    // Same truncation, plus a baseline that also lost Dutch: both sides agree
    // on a smaller world, and the gate must still refuse it.
    let canonical = cleanItems()
    let truncated = canonical.filter { $0.language != "nl" }
    let results = cleanResults().filter { $0.item.language != "nl" }
    var stored = baseline()
    for key in stored.aggregates.keys where key.contains("|nl|") {
        stored.aggregates[key] = nil
    }
    let outcome = evaluate(stored, results: results, items: canonical, constructed: truncated)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("built no task") })
    #expect(outcome.failures.contains { $0.contains("baseline is missing Parakeet|nl|clean") })
}

@Test func manifestMissingALanguageFailsClosed() {
    let truncated = cleanItems().filter { $0.language != "nl" }
    let results = cleanResults().filter { $0.item.language != "nl" }
    let outcome = evaluate(baseline(), results: results, items: truncated)
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("no expected item for language nl") })
}

@Test func constructedItemOutsideTheManifestFailsClosed() {
    let extra = GateItem(id: "not-in-corpus", language: "en", profile: "clean")
    let outcome = evaluate(baseline(), results: cleanResults(), constructed: cleanItems() + [extra])
    #expect(!outcome.passed)
    #expect(outcome.failures.contains { $0.contains("not-in-corpus") && $0.contains("canonical corpus does not define") })
}

@Test func relabelledResultsFailClosed() {
    // Codex's probe: keep every result, but relabel one item's Dutch results
    // as English. Matching by id alone let those results cover the Dutch item,
    // and the remaining Dutch items kept its cells populated, so the run
    // passed 30/30 cells and every item — the identity must be matched whole.
    let results = cleanResults().map { result -> GateResult in
        guard result.item.id == "clean-nl" else { return result }
        return GateResult(
            engine: result.engine,
            item: GateItem(id: result.item.id, language: "en", profile: "clean"),
            wer: result.wer
        )
    }
    let outcome = evaluate(baseline(), results: results)
    #expect(!outcome.passed)
    #expect(outcome.succeededItems == 4)
    #expect(outcome.failures.contains { $0.contains("clean-nl (en/clean): unexpected result identity") })
    #expect(outcome.failures.contains { $0.contains("clean-nl (nl/clean): no result from") })
}

@Test func checkedInBaselineExposesThe35CleanCellsRegressionModeRuns() throws {
    let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let data = try Data(contentsOf: packageRoot.appendingPathComponent("baseline.json"))
    let baseline = try JSONDecoder().decode(Baseline.self, from: data)

    #expect(baseline.schema == Baseline.currentSchema)
    #expect(baseline.aggregates.count == 185)
    let cleanCells = baseline.aggregates.keys.filter { $0.hasSuffix("|clean") }
    #expect(cleanCells.count == 35)
    let engines = Set(cleanCells.map { $0.split(separator: "|")[0] })
    let languages = Set(cleanCells.map { $0.split(separator: "|")[1] })
    #expect(engines.count == 7)
    #expect(languages.count == 5)
    // Every engine × language combination the gate requires is actually recorded.
    for engine in gateEngines + ["Nemotron (Auto)"] {
        for language in gateLanguages {
            #expect(baseline.aggregates["\(engine)|\(language)|clean"] != nil)
        }
    }
}
