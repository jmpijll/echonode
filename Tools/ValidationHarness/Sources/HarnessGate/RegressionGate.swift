import Foundation

/// The persisted baseline: mean WER per "engine|language|profile" cell.
public struct Baseline: Codable, Sendable {
    public static let currentSchema = 1

    public var schema: Int
    public var aggregates: [String: Double]

    public init(schema: Int = Baseline.currentSchema, aggregates: [String: Double]) {
        self.schema = schema
        self.aggregates = aggregates
    }
}

/// One corpus item regression mode promises to run. The profile is part of
/// the identity because a cell is only comparable to baseline cells that
/// cover the same profile.
public struct GateItem: Hashable, Sendable {
    public let id: String
    public let language: String
    public let profile: String

    public init(id: String, language: String, profile: String) {
        self.id = id
        self.language = language
        self.profile = profile
    }
}

/// One engine's outcome for one item. `error` is the decisive field: an
/// errored item never counts as measured, however plausible its WER is.
public struct GateResult: Sendable {
    public let engine: String
    public let item: GateItem
    public let wer: Double
    public let error: String?

    public init(engine: String, item: GateItem, wer: Double, error: String? = nil) {
        self.engine = engine
        self.item = item
        self.wer = wer
        self.error = error
    }
}

public struct GateOutcome: Sendable {
    public let passed: Bool
    public let failures: [String]
    public let expectedEngines: [String]
    public let expectedCells: Int
    public let comparedCells: Int
    public let expectedItems: Int
    public let succeededItems: Int
    public let comparedResults: Int
}

/// Decides whether a regression run actually covered what it claims to check.
/// Deliberately pure and model-free so it is testable offline: a gate that
/// passes on an empty run is worse than no gate at all.
public enum RegressionGate {
    /// The required coverage is fixed by the caller before any task is built
    /// — `expectedEngines` × `expectedLanguages` × the profiles the mode
    /// promises — never by the baseline or by the items that happen to end up
    /// constructed. A baseline that lost a cell or an engine column, a task
    /// list that lost an item or a language, and a result set that lost an
    /// engine all fail, instead of quietly shrinking what is checked. Every
    /// required cell must be present in the baseline and hold a finite,
    /// non-negative WER; every expected item must have been built and must
    /// have a valid, successful result from every expected engine, matched on
    /// the whole identity (id, language and profile) so a relabelled result
    /// cannot cover a different item. A result outside the canonical set is a
    /// failure, not something to ignore.
    public static func evaluate(
        baseline: Baseline?,
        expectedEngines: [String],
        expectedLanguages: [String],
        engineErrors: [String: String] = [:],
        expectedItems: [GateItem],
        constructedItems: [GateItem],
        expectedProfiles: Set<String>,
        results: [GateResult]
    ) -> GateOutcome {
        let engines = Set(expectedEngines).sorted()
        let languages = Set(expectedLanguages).sorted()
        let profiles = expectedProfiles.sorted()

        // What this run promises to measure, independent of the baseline and
        // of whatever the task builder produced.
        var requiredCells: [String] = []
        for engine in engines {
            for language in languages {
                for profile in profiles {
                    requiredCells.append("\(engine)|\(language)|\(profile)")
                }
            }
        }

        guard let baseline else {
            return GateOutcome(
                passed: false,
                failures: ["baseline.json is missing or unreadable — the gate cannot verify coverage"],
                expectedEngines: engines, expectedCells: requiredCells.count, comparedCells: 0,
                expectedItems: expectedItems.count, succeededItems: 0, comparedResults: 0
            )
        }

        var failures: [String] = []
        if baseline.schema != Baseline.currentSchema {
            failures.append("baseline schema \(baseline.schema) is not supported (expected \(Baseline.currentSchema))")
        }
        if engines.isEmpty {
            failures.append("regression mode named no engines — nothing could be compared")
        }
        if languages.isEmpty {
            failures.append("regression mode named no languages — nothing could be compared")
        }
        if profiles.isEmpty {
            failures.append("regression mode named no profiles — nothing could be compared")
        }
        if expectedItems.isEmpty {
            failures.append("the canonical corpus defines no items for this mode — nothing would be measured")
        }
        for key in baseline.aggregates.keys.sorted() {
            if key.split(separator: "|", omittingEmptySubsequences: false).count != 3 {
                failures.append("baseline cell '\(key)' is not engine|language|profile")
            }
        }

        // Every expected language must be represented, and no item may fall
        // outside the promised languages.
        for language in languages {
            if !expectedItems.contains(where: { $0.language == language }) {
                failures.append("no expected item for language \(language) — the run cannot measure it")
            }
        }
        for item in expectedItems where !languages.contains(item.language) {
            failures.append("\(item.id): language \(item.language) is not one regression mode promises")
        }

        // The constructed task list must match the canonical one: a builder
        // that silently drops items would otherwise shrink item coverage
        // before any result exists.
        let constructed = Set(constructedItems)
        if constructedItems.isEmpty {
            failures.append("the run built no tasks — nothing would be measured")
        } else {
            for item in expectedItems where !constructed.contains(item) {
                failures.append("\(item.id) (\(item.language)/\(item.profile)): built no task — the run would silently skip it")
            }
            let expectedSet = Set(expectedItems)
            for item in constructed.sorted(by: { $0.id < $1.id }) where !expectedSet.contains(item) {
                failures.append(
                    "\(item.id) (\(item.language)/\(item.profile)): built a task the canonical corpus does not define for this profile"
                )
            }
        }

        // Every required cell must exist in the baseline and hold a usable WER.
        var requiredBaselines: [String: Double] = [:]
        for key in requiredCells {
            guard let baseValue = baseline.aggregates[key] else {
                failures.append(
                    "baseline is missing \(key) — a run could not cover it; re-record deliberately with bench --write-baseline"
                )
                continue
            }
            guard baseValue.isFinite, baseValue >= 0 else {
                failures.append(
                    "baseline cell \(key): \(describe(baseValue)) is not a valid WER — re-record deliberately with bench --write-baseline"
                )
                continue
            }
            requiredBaselines[key] = baseValue
        }

        // Match results by the whole identity, not just the id: a relabelled
        // or re-profiled result must not stand in for a canonical item, and
        // must not move a cell's mean. A result outside the canonical set is
        // reported rather than silently ignored.
        let expectedSet = Set(expectedItems)
        let expectedByID = Dictionary(expectedItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let relevant = results.filter { expectedSet.contains($0.item) }
        for result in results where !expectedSet.contains(result.item) {
            let identity = "\(result.item.id) (\(result.item.language)/\(result.item.profile))"
            if let canonical = expectedByID[result.item.id] {
                failures.append(
                    "[\(result.engine)] \(identity): unexpected result identity — the canonical corpus defines it as \(canonical.language)/\(canonical.profile)"
                )
            } else {
                failures.append("[\(result.engine)] \(identity): unexpected result identity — not in the canonical corpus")
            }
        }

        var erroredEngines: [GateItem: Set<String>] = [:] // item → engines that threw
        for result in relevant {
            guard let error = result.error else { continue }
            erroredEngines[result.item, default: []].insert(result.engine)
            failures.append("[\(result.engine)] \(result.item.id): recognition failed — \(error)")
        }

        // Actual cell means, from successful, valid results only.
        var sums: [String: (total: Double, count: Int)] = [:]
        var successful: [GateResult] = []
        var invalidEngines: [GateItem: Set<String>] = [:] // item → engines whose WER was unusable
        for result in relevant where result.error == nil {
            guard result.wer.isFinite, result.wer >= 0 else {
                invalidEngines[result.item, default: []].insert(result.engine)
                failures.append(
                    "[\(result.engine)] \(result.item.id): WER \(describe(result.wer)) is not a valid measurement"
                )
                continue
            }
            successful.append(result)
            let key = "\(result.engine)|\(result.item.language)|\(result.item.profile)"
            let entry = sums[key] ?? (0, 0)
            sums[key] = (entry.total + result.wer, entry.count + 1)
        }
        var means = sums.mapValues { $0.total / Double(max($0.count, 1)) }
        // Means are only as trustworthy as what went into them; a non-finite
        // mean must never be compared (NaN would pass every `>` check).
        for (key, mean) in means where !mean.isFinite || mean < 0 {
            failures.append("\(key): mean WER \(describe(mean)) is not a valid measurement")
            means[key] = nil
        }

        let failedEngines = Set(engineErrors.keys)
        for engine in failedEngines.sorted() {
            failures.append("[\(engine)] failed to load — \(engineErrors[engine] ?? "unknown error")")
        }

        var succeededItems = 0
        for item in expectedItems where constructed.contains(item) {
            let measured = Set(successful.filter { $0.item == item }.map(\.engine))
            let alreadyReported = erroredEngines[item] ?? []
            let invalid = invalidEngines[item] ?? []
            let missing = Set(engines)
                .subtracting(measured)
                .subtracting(alreadyReported)
                .subtracting(invalid)
                .subtracting(failedEngines)
                .sorted()
            if !missing.isEmpty {
                failures.append(
                    "\(item.id) (\(item.language)/\(item.profile)): no result from \(missing.joined(separator: ", ")) — skipped input or truncated run"
                )
            } else if alreadyReported.isEmpty, invalid.isEmpty, engines.allSatisfy(measured.contains) {
                succeededItems += 1
            }
        }

        var comparedCells = 0
        for (key, baseValue) in requiredBaselines.sorted(by: { $0.key < $1.key }) {
            guard let mean = means[key] else {
                failures.append("baseline cell \(key): no successful results in this run — engine did not run or every item failed")
                continue
            }
            comparedCells += 1
            let tolerance = max(0.03, baseValue * 0.5)
            if mean > baseValue + tolerance {
                failures.append("\(key): \(percent(baseValue)) → \(percent(mean)) (tolerance +\(percent(tolerance)))")
            }
        }

        let passed = failures.isEmpty
            && !requiredCells.isEmpty
            && !expectedItems.isEmpty
            && comparedCells == requiredCells.count
            && succeededItems == expectedItems.count

        return GateOutcome(
            passed: passed,
            failures: failures,
            expectedEngines: engines,
            expectedCells: requiredCells.count,
            comparedCells: comparedCells,
            expectedItems: expectedItems.count,
            succeededItems: succeededItems,
            comparedResults: successful.count
        )
    }

    private static func describe(_ value: Double) -> String {
        value.isFinite ? String(format: "%.3f", value) : "\(value)"
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }
}
