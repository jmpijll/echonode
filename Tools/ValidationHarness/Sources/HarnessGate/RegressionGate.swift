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

/// Decides whether a regression run actually covered the baseline it claims
/// to check. Deliberately pure and model-free so it is testable offline:
/// a gate that passes on an empty run is worse than no gate at all.
public enum RegressionGate {
    /// Every baseline cell in `expectedProfiles` is a mandatory comparison,
    /// and every expected item must have a successful result for every
    /// engine that baseline cell names. Missing baseline, missing cells,
    /// skipped items, load/recognition errors, and WER regressions all fail.
    public static func evaluate(
        baseline: Baseline?,
        expectedItems: [GateItem],
        expectedProfiles: Set<String>,
        results: [GateResult]
    ) -> GateOutcome {
        guard let baseline else {
            return GateOutcome(
                passed: false,
                failures: ["baseline.json is missing or unreadable — the gate cannot verify coverage"],
                expectedEngines: [], expectedCells: 0, comparedCells: 0,
                expectedItems: expectedItems.count, succeededItems: 0, comparedResults: 0
            )
        }

        var failures: [String] = []
        if baseline.schema != Baseline.currentSchema {
            failures.append("baseline schema \(baseline.schema) is not supported (expected \(Baseline.currentSchema))")
        }

        // What the baseline promises this mode will measure.
        var expectedCells: [String: (engine: String, language: String, profile: String)] = [:]
        for key in baseline.aggregates.keys {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else {
                failures.append("baseline cell '\(key)' is not engine|language|profile")
                continue
            }
            guard expectedProfiles.contains(parts[2]) else { continue }
            expectedCells[key] = (parts[0], parts[1], parts[2])
        }
        if expectedCells.isEmpty {
            failures.append(
                "baseline defines no cells for profile(s) \(expectedProfiles.sorted().joined(separator: ", ")) — nothing to compare"
            )
        }
        if expectedItems.isEmpty {
            failures.append("regression run built no expected items — nothing would be measured")
        }

        let expectedIDs = Set(expectedItems.map(\.id))
        // Results for items or profiles regression mode never promised are
        // not part of the measurement and must not move a cell's mean.
        let relevant = results.filter { expectedProfiles.contains($0.item.profile) && expectedIDs.contains($0.item.id) }

        var erroredEngines: [String: Set<String>] = [:] // item id → engines that threw
        for result in relevant {
            guard let error = result.error else { continue }
            erroredEngines[result.item.id, default: []].insert(result.engine)
            failures.append("[\(result.engine)] \(result.item.id): recognition failed — \(error)")
        }

        // Actual cell means, from successful results only.
        var sums: [String: (total: Double, count: Int)] = [:]
        var successful: [GateResult] = []
        for result in relevant where result.error == nil {
            successful.append(result)
            let key = "\(result.engine)|\(result.item.language)|\(result.item.profile)"
            let entry = sums[key] ?? (0, 0)
            sums[key] = (entry.total + result.wer, entry.count + 1)
        }
        let means = sums.mapValues { $0.total / Double(max($0.count, 1)) }

        // Which engines each language/profile combination requires.
        var requiredEngines: [String: Set<String>] = [:]
        for cell in expectedCells.values {
            requiredEngines["\(cell.language)|\(cell.profile)", default: []].insert(cell.engine)
        }

        var succeededItems = 0
        for item in expectedItems {
            guard let engines = requiredEngines["\(item.language)|\(item.profile)"], !engines.isEmpty else {
                failures.append("baseline has no cells for \(item.language)/\(item.profile) — \(item.id) cannot be checked")
                continue
            }
            let measured = Set(successful.filter { $0.item.id == item.id }.map(\.engine))
            let alreadyReported = erroredEngines[item.id] ?? []
            let missing = engines.subtracting(measured).subtracting(alreadyReported).sorted()
            if !missing.isEmpty {
                failures.append(
                    "\(item.id) (\(item.language)/\(item.profile)): no result from \(missing.joined(separator: ", ")) — skipped input or truncated run"
                )
            } else if alreadyReported.isEmpty, engines.isSubset(of: measured) {
                succeededItems += 1
            }
        }

        var comparedCells = 0
        for (key, _) in expectedCells {
            guard let mean = means[key], let baseValue = baseline.aggregates[key] else {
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
            && !expectedCells.isEmpty
            && !expectedItems.isEmpty
            && comparedCells == expectedCells.count
            && succeededItems == expectedItems.count

        return GateOutcome(
            passed: passed,
            failures: failures,
            expectedEngines: Set(expectedCells.values.map(\.engine)).sorted(),
            expectedCells: expectedCells.count,
            comparedCells: comparedCells,
            expectedItems: expectedItems.count,
            succeededItems: succeededItems,
            comparedResults: successful.count
        )
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }
}
