import AVFoundation
import FluidAudio
import Foundation
import HarnessGate
import Speech
import WhisperKit

// M46's benchmark mode: WER per engine × language × profile, with a
// persisted baseline and a regression gate. This is the "referee" the
// M45–M57 roadmap's engine-consolidation (M47) and language-parity (M48)
// decisions read from.

// MARK: - Task & result types

struct BenchTask {
    let id: String
    let language: String
    /// "clean", "voice", a DegradationProfile rawValue, or "fleurs".
    let profile: String
    /// "synthetic" or "fleurs".
    let source: String
    /// Content category ("clean", "jargon", "veryShort", "codeswitch",
    /// "longform", "fleurs", ...) — the first full run proved profile-level
    /// aggregates alone mislead badly: the deliberately-hard categories
    /// (very-short, jargon, spoken-number formatting) dominated the mean and
    /// made "clean profile" look worse than real FLEURS speech.
    let category: String
    let reference: String
    let audioURL: URL
}

struct BenchRecord: Codable {
    let engine: String
    let id: String
    let language: String
    let profile: String
    let source: String
    let category: String
    let wer: Double
    let elapsedSeconds: Double
    let transcript: String
    var error: String?
}

/// Honest category label for a corpus item — V2 additions reuse
/// `CorpusItem.Category` loosely (they predate no dedicated cases), so the
/// id prefix is the source of truth for them.
func benchCategory(for item: CorpusItem) -> String {
    if item.id.hasPrefix("cs-") {
        return "codeswitch"
    }
    if item.id.hasPrefix("lf-") {
        return "longform"
    }
    if item.id.hasPrefix("num2-") {
        return "numbers2"
    }
    return item.category.rawValue
}

struct BenchReport: Codable {
    let generatedAtISO8601: String
    let itemCount: Int
    let records: [BenchRecord]
    /// "engine|language|profile" → mean WER
    let aggregates: [String: Double]
}

// MARK: - Options

struct BenchOptions {
    var fleursSamplePerLanguage: Int? = 60 // nil = all downloaded clips
    var includeFleurs = true
    var includeMultiVoice = true
    var includeDegraded = true
    var includeSenseVoice = true
    var smoke = false
    var writeBaseline = false
    var regressionOnly = false
}

// MARK: - Task-list construction

func buildBenchTasks(options: BenchOptions) throws -> [BenchTask] {
    try AudioLab.ensureDirectories()
    var tasks: [BenchTask] = []
    let baseItems = options.smoke
        ? corpus.filter { $0.category == .clean }.reduce(into: [CorpusItem]()) { acc, item in
            if acc.filter({ $0.language == item.language }).count < 2 {
                acc.append(item)
            }
        }
        : corpus + (options.regressionOnly ? [] : corpusV2Extra)

    // Tier 1: every synthetic item, default voice, clean profile. Items with
    // embedded say-control markup or deliberate trailing silence keep their
    // M44 role and are excluded from WER scoring noise by their own text
    // being the reference — the silence probe stays M44-only.
    for item in baseItems where item.trailingSilenceSeconds == 0 {
        let url = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: item.voice)
        tasks.append(BenchTask(
            id: item.id, language: item.language, profile: "clean", source: "synthetic",
            category: benchCategory(for: item), reference: strippedReference(item.text), audioURL: url
        ))
    }

    if options.regressionOnly || options.smoke {
        return tasks
    }

    // Tier 2: multi-voice matrix.
    if options.includeMultiVoice {
        for item in corpus where multiVoiceTextIDs.contains(item.id) {
            for voice in VoiceInventory.alternateVoices(for: item.language) {
                let url = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: voice)
                tasks.append(BenchTask(
                    id: "\(item.id)@\(voice)", language: item.language, profile: "voice", source: "synthetic",
                    category: benchCategory(for: item), reference: strippedReference(item.text), audioURL: url
                ))
            }
        }
    }

    // Tier 3: degradation profiles over the bounded subset.
    if options.includeDegraded {
        for item in corpus where degradationTextIDs.contains(item.id) {
            let cleanURL = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: item.voice)
            for profile in DegradationProfile.allCases {
                let url = try AudioLab.degradedWAV(of: cleanURL, profile: profile)
                tasks.append(BenchTask(
                    id: "\(item.id)#\(profile.rawValue)", language: item.language, profile: profile.rawValue,
                    source: "synthetic", category: benchCategory(for: item),
                    reference: strippedReference(item.text), audioURL: url
                ))
            }
        }
    }

    // Tier 4: FLEURS real speech.
    if options.includeFleurs {
        for language in ["en", "nl", "de", "fr", "es"] {
            let items = try Fleurs.manifest(language: language, sample: options.fleursSamplePerLanguage)
            if items.isEmpty {
                print("WARNING: no FLEURS items for \(language) — run `fetch-fleurs` first")
            }
            for item in items {
                tasks.append(BenchTask(
                    id: item.id, language: language, profile: "fleurs", source: "fleurs",
                    category: "fleurs", reference: item.reference, audioURL: item.audioURL
                ))
            }
        }
    }
    return tasks
}

/// References for WER come from the spoken text — minus say-control markup
/// like "[[slnc 1500]]", which is an instruction to the synthesizer, not a
/// word anyone speaks.
func strippedReference(_ text: String) -> String {
    text.replacingOccurrences(of: "\\[\\[[^\\]]*\\]\\]", with: " ", options: .regularExpression)
}

// MARK: - SenseVoice (benchmark-only candidate column)

/// SenseVoiceSmall via the same pinned FluidAudio — zh/en/ja/ko/yue only,
/// so it competes on English alone here; every other language is skipped
/// with an explicit note rather than silently scored 100% WER.
func loadSenseVoice() async throws -> SenseVoiceManager {
    try await SenseVoiceManager.load()
}

func runSenseVoice(manager: SenseVoiceManager, samples: [Float]) async -> (String, Double, String?) {
    do {
        let start = Date()
        let text = try await manager.transcribe(audio: samples)
        return (text, Date().timeIntervalSince(start), nil)
    } catch {
        return ("", 0, "\(error)")
    }
}

// MARK: - Bench orchestration

/// What regression mode promises to measure. All three are named here —
/// never read from the baseline, and never derived from the tasks that end up
/// constructed — so a baseline that lost a column, or a task list that lost a
/// language, fails the gate instead of quietly shrinking what "everything
/// passed" means. `regressionLanguages` must match the checked-in corpus'
/// languages; `HarnessCoreTests` asserts that against the canonical manifest.
let regressionEngines = ["Parakeet", "Parakeet Ultra", "Whisper", "Apple Speech", "Nemotron", "Nemotron (Auto)", "Apple Speech (Streaming)"]
let regressionLanguages = ["en", "nl", "de", "fr", "es"]
let regressionProfile = "clean"

/// The regression profile's canonical task list, taken from the checked-in
/// corpus before any audio is built: every item the run is supposed to
/// measure. `buildBenchTasks` filters the corpus the same way (no trailing
/// silence), so this is the expectation the constructed tasks are held to.
func canonicalRegressionItems() -> [GateItem] {
    corpus
        .filter { $0.trailingSilenceSeconds == 0 }
        .map { GateItem(id: $0.id, language: $0.language, profile: regressionProfile) }
}

func runBench(options: BenchOptions) async throws {
    let tasks = try buildBenchTasks(options: options)
    print("Harness 2.0 bench — \(tasks.count) audio items")

    print("Loading engines...")
    // Regression mode reports load failures through the gate (exit 2 with a
    // reason) instead of aborting before it is evaluated. The full bench
    // keeps failing loudly, since a partially loaded bench is not a bench.
    var engineLoadErrors: [String: String] = [:]

    async let parakeetTask = loadParakeet()
    async let parakeetUltraTask = loadParakeetUltra()
    async let nemotronTask = loadNemotron()

    let parakeet: AsrManager?
    if options.regressionOnly {
        do {
            parakeet = try await parakeetTask
            print("  Parakeet ready")
        } catch {
            parakeet = nil
            engineLoadErrors["Parakeet"] = "\(error)"
            print("  Parakeet load failed — \(error)")
        }
    } else {
        parakeet = try await parakeetTask
        print("  Parakeet ready")
    }

    let parakeetUltra: AsrManager?
    if options.regressionOnly {
        do {
            parakeetUltra = try await parakeetUltraTask
            print("  Parakeet Ultra ready")
        } catch {
            parakeetUltra = nil
            engineLoadErrors["Parakeet Ultra"] = "\(error)"
            print("  Parakeet Ultra load failed — \(error)")
        }
    } else {
        parakeetUltra = try await parakeetUltraTask
        print("  Parakeet Ultra ready")
    }

    let nemotron: UnifiedNemotronHarness?
    if options.regressionOnly {
        do {
            nemotron = try await nemotronTask
            print("  Nemotron ready")
        } catch {
            nemotron = nil
            engineLoadErrors["Nemotron"] = "\(error)"
            engineLoadErrors["Nemotron (Auto)"] = "\(error)"
            print("  Nemotron load failed — \(error)")
        }
    } else {
        nemotron = try await nemotronTask
        print("  Nemotron ready")
    }

    var whisper: WhisperKit?
    var whisperLoadError: String?
    for attempt in 1 ... 3 where whisper == nil {
        do {
            whisper = try await loadWhisper()
        } catch {
            whisperLoadError = "\(error)"
            print("  Whisper load failed (attempt \(attempt)) — \(error)")
        }
    }
    if whisper == nil {
        print("  Whisper UNAVAILABLE — skipped this run")
        if options.regressionOnly {
            engineLoadErrors["Whisper"] = whisperLoadError ?? "load returned no model"
        }
    } else {
        print("  Whisper ready")
    }

    var senseVoice: SenseVoiceManager?
    if options.includeSenseVoice {
        // The model download has no timeout of its own and was observed
        // hanging indefinitely on a rate-limited HF connection — bound it,
        // and skip the column rather than stall the whole bench.
        senseVoice = try? await withThrowingTaskGroup(of: SenseVoiceManager.self) { group in
            group.addTask { try await loadSenseVoice() }
            group.addTask {
                try await Task.sleep(for: .seconds(180))
                throw NSError(domain: "harness", code: 30, userInfo: [NSLocalizedDescriptionKey: "SenseVoice load timed out"])
            }
            let first = try await group.next()
            group.cancelAll()
            return first!
        }
        print(senseVoice == nil ? "  SenseVoice unavailable/timed out — column skipped" : "  SenseVoice ready (English-only column)")
    }

    var records: [BenchRecord] = []
    for (index, task) in tasks.enumerated() {
        if index % 25 == 0 || index == tasks.count - 1 {
            print("[\(index + 1)/\(tasks.count)] \(task.id) (\(task.language)/\(task.profile))")
        }
        let samples: [Float]
        do {
            samples = try loadSamples(from: task.audioURL)
        } catch {
            print("  SKIP \(task.id): audio load failed — \(error)")
            continue
        }

        func record(_ engine: String, _ transcript: String, _ elapsed: Double, _ error: String?) {
            records.append(BenchRecord(
                engine: engine, id: task.id, language: task.language, profile: task.profile,
                source: task.source, category: task.category,
                wer: error == nil ? WER.compute(reference: task.reference, hypothesis: transcript) : 1.0,
                elapsedSeconds: elapsed, transcript: transcript, error: error
            ))
        }

        if let parakeet {
            let parakeetRun = await runParakeet(manager: parakeet, samples: samples, language: task.language)
            record("Parakeet", parakeetRun.transcript, parakeetRun.elapsedSeconds, parakeetRun.error)
        }

        if let parakeetUltra {
            // Scored as the app delivers it: the engine drops Ultra's `<unk>` marker.
            let ultraRun = await runParakeet(manager: parakeetUltra, samples: samples, language: task.language)
            record("Parakeet Ultra", UnknownTokenFilter.strip(ultraRun.transcript), ultraRun.elapsedSeconds, ultraRun.error)
        }

        if let pipe = whisper {
            let run = await runWhisper(pipe: pipe, samples: samples, language: task.language, terms: [])
            record("Whisper", run.transcript, run.elapsedSeconds, run.error)
        }

        let appleRun = await runAppleSpeech(samples: samples, language: task.language, terms: [])
        record("Apple Speech", appleRun.transcript, appleRun.elapsedSeconds, appleRun.error)

        if let nemotron {
            let nemotronRun = await runNemotron(manager: nemotron, samples: samples, language: task.language, chunked: false)
            record("Nemotron", nemotronRun.transcript, nemotronRun.elapsedSeconds, nemotronRun.error)
            let autoRun = await runNemotron(manager: nemotron, samples: samples, language: nil, chunked: false)
            record("Nemotron (Auto)", autoRun.transcript, autoRun.elapsedSeconds, autoRun.error)
        }

        let appleStreamRun = await runAppleSpeechStreaming(samples: samples, language: task.language, terms: [], chunked: false)
        record("Apple Speech (Streaming)", appleStreamRun.transcript, appleStreamRun.elapsedSeconds, appleStreamRun.error)

        if let sense = senseVoice, task.language == "en" {
            let (text, elapsed, error) = await runSenseVoice(manager: sense, samples: samples)
            record("SenseVoice*", text, elapsed, error)
        }
    }

    // Aggregate.
    var sums: [String: (total: Double, count: Int)] = [:]
    for r in records where r.error == nil {
        let key = "\(r.engine)|\(r.language)|\(r.profile)"
        let entry = sums[key] ?? (0, 0)
        sums[key] = (entry.total + r.wer, entry.count + 1)
    }
    let aggregates = sums.mapValues { $0.total / Double(max($0.count, 1)) }

    let report = BenchReport(
        generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
        itemCount: tasks.count, records: records, aggregates: aggregates
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let reportURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(options.regressionOnly ? "regression-report.json" : "bench-report.json")
    try encoder.encode(report).write(to: reportURL)
    print("\nReport written to \(reportURL.lastPathComponent)")

    printAggregateTable(aggregates)
    printCategoryTable(records)

    let baselineURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("baseline.json")
    if options.writeBaseline {
        try encoder.encode(Baseline(aggregates: aggregates)).write(to: baselineURL)
        print("Baseline written to baseline.json (\(aggregates.count) cells)")
    } else if options.regressionOnly {
        compareToBaseline(tasks: tasks, records: records, engineLoadErrors: engineLoadErrors, baselineURL: baselineURL)
    }
}

func printAggregateTable(_ aggregates: [String: Double]) {
    let engines = Set(aggregates.keys.map { $0.split(separator: "|")[0] }).sorted()
    let cells = aggregates.map { key, value -> (String, String, String, Double) in
        let parts = key.split(separator: "|").map(String.init)
        return (parts[0], parts[1], parts[2], value)
    }
    print("\n| Engine | Language | Profile | Mean WER |")
    print("| --- | --- | --- | --- |")
    for engine in engines {
        for cell in cells.filter({ $0.0 == engine }).sorted(by: { ($0.1, $0.2) < ($1.1, $1.2) }) {
            print("| \(cell.0) | \(cell.1) | \(cell.2) | \(String(format: "%.1f%%", cell.3 * 100)) |")
        }
    }
}

/// Second view: mean WER per engine × content category over the clean
/// (undegraded, default-voice) synthetic tier plus FLEURS — the first full
/// run proved this slice is where the real story lives; profile-level means
/// alone made hard categories look like engine failures.
func printCategoryTable(_ records: [BenchRecord]) {
    let relevant = records.filter { $0.error == nil && ($0.profile == "clean" || $0.profile == "fleurs") }
    guard !relevant.isEmpty else { return }
    var sums: [String: (Double, Int)] = [:]
    for r in relevant {
        let key = "\(r.engine)|\(r.category)"
        let entry = sums[key] ?? (0, 0)
        sums[key] = (entry.0 + r.wer, entry.1 + 1)
    }
    let engines = Set(relevant.map(\.engine)).sorted()
    let categories = Set(relevant.map(\.category)).sorted()
    print("\nPer-category (clean synthetic + FLEURS, all languages pooled):")
    print("| Engine | " + categories.joined(separator: " | ") + " |")
    print("| --- | " + categories.map { _ in "---" }.joined(separator: " | ") + " |")
    for engine in engines {
        let cells = categories.map { category -> String in
            guard let (total, count) = sums["\(engine)|\(category)"], count > 0 else { return "—" }
            return String(format: "%.0f%%", total / Double(count) * 100)
        }
        print("| \(engine) | " + cells.joined(separator: " | ") + " |")
    }
}

/// The pre-tag regression gate. A passing gate must mean the intended cases
/// actually ran: `regressionEngines` × `regressionLanguages` × the profile is
/// the mandatory baseline coverage, the constructed tasks must match the
/// canonical corpus manifest, and every canonical item needs a valid,
/// successful result from every engine. A missing baseline, missing or invalid
/// baseline cell, truncated or over-broad task list, skipped item, engine load
/// error, recognition error, invalid measurement, or WER regression all fail —
/// a run that measured less must never pass just because the part it did
/// measure looks fine.
///
/// Tolerance is the larger of +3 WER points absolute or 1.5× the baseline —
/// small corpora are noisy, so the gate catches real regressions (an engine
/// breaking on a language) rather than single-item jitter.
func compareToBaseline(
    tasks: [BenchTask], records: [BenchRecord], engineLoadErrors: [String: String], baselineURL: URL
) {
    let baseline = (try? Data(contentsOf: baselineURL))
        .flatMap { try? JSONDecoder().decode(Baseline.self, from: $0) }
    let outcome = RegressionGate.evaluate(
        baseline: baseline,
        expectedEngines: regressionEngines,
        expectedLanguages: regressionLanguages,
        engineErrors: engineLoadErrors,
        expectedItems: canonicalRegressionItems(),
        constructedItems: tasks.map { GateItem(id: $0.id, language: $0.language, profile: $0.profile) },
        expectedProfiles: [regressionProfile],
        results: records.map {
            GateResult(
                engine: $0.engine,
                item: GateItem(id: $0.id, language: $0.language, profile: $0.profile),
                wer: $0.wer,
                error: $0.error
            )
        }
    )

    if outcome.passed {
        print(
            "\nREGRESSION GATE: PASS — \(outcome.comparedCells)/\(outcome.expectedCells) cells compared "
                + "(\(outcome.expectedEngines.joined(separator: ", "))), "
                + "\(outcome.succeededItems)/\(outcome.expectedItems) items succeeded"
        )
    } else {
        print(
            "\nREGRESSION GATE: FAIL — \(outcome.failures.count) problem(s); "
                + "\(outcome.comparedCells)/\(outcome.expectedCells) cells compared, "
                + "\(outcome.succeededItems)/\(outcome.expectedItems) items succeeded:"
        )
        outcome.failures.forEach { print("  \($0)") }
        exit(2)
    }
}
