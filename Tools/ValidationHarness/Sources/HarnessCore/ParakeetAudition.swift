import FluidAudio
import Foundation

// Parakeet model audition: one Parakeet version per process, then a paired
// comparison of the saved reports. Peak memory is a per-process high-water
// mark, so each version has to run in its own process for the figure to mean
// anything.
//
//   ValidationHarness parakeet-audition <v3|ultra> [--tag name] [--fleurs-sample N]
//   ValidationHarness parakeet-audition-report <baseline.json> <candidate.json>
//
// This is deliberately not part of `bench`/`regression`: the candidate is not
// in `baseline.json` and does not gate a release.

public struct AuditionRecord: Codable {
    let id: String
    let language: String
    let profile: String
    let source: String
    let category: String
    let reference: String
    let transcript: String
    let wer: Double
    let elapsedSeconds: Double
    let audioSeconds: Double
    var error: String?
}

public struct AuditionReport: Codable {
    let variant: String
    let generatedAtISO8601: String
    let modelDirectory: String
    let modelBytes: Int
    let loadSeconds: Double
    /// Core ML loads lazily, so the first transcription carries the model
    /// preparation that `loadSeconds` does not.
    let firstTranscriptSeconds: Double?
    let peakFootprintAfterLoadBytes: Int
    let peakFootprintBytes: Int
    let maxResidentBytes: Int
    let records: [AuditionRecord]
}

let unknownToken = "<unk>"

extension AuditionReport {
    /// The report with `<unk>` removed from every transcript and each item's
    /// WER recomputed, i.e. what an app that filters the token would score.
    func strippingUnknownToken() -> AuditionReport {
        let cleaned = records.map { record -> AuditionRecord in
            let text = record.transcript.replacingOccurrences(of: unknownToken, with: " ")
                .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return AuditionRecord(
                id: record.id, language: record.language, profile: record.profile, source: record.source,
                category: record.category, reference: record.reference, transcript: text,
                wer: record.error == nil ? WER.compute(reference: record.reference, hypothesis: text) : record.wer,
                elapsedSeconds: record.elapsedSeconds, audioSeconds: record.audioSeconds, error: record.error
            )
        }
        return AuditionReport(
            variant: variant + " (unk stripped)", generatedAtISO8601: generatedAtISO8601,
            modelDirectory: modelDirectory, modelBytes: modelBytes, loadSeconds: loadSeconds,
            firstTranscriptSeconds: firstTranscriptSeconds,
            peakFootprintAfterLoadBytes: peakFootprintAfterLoadBytes, peakFootprintBytes: peakFootprintBytes,
            maxResidentBytes: maxResidentBytes, records: cleaned
        )
    }
}

enum AuditionVariant: String {
    case v3
    case ultra

    var version: AsrModelVersion {
        switch self {
        case .v3: .v3
        case .ultra: .ultra
        }
    }

    /// v3 loads from the app's own models folder exactly as the app does;
    /// Ultra goes to FluidAudio's default cache, which is where a later
    /// cleanup has to look.
    var downloadDirectory: URL? {
        switch self {
        case .v3: appSupportDir.appending(path: "Models/parakeet", directoryHint: .notDirectory)
        case .ultra: nil
        }
    }
}

// MARK: - Process memory

private func vmInfo() -> task_vm_info_data_t? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return status == KERN_SUCCESS ? info : nil
}

/// Peak physical footprint, the number Activity Monitor's "Memory" column
/// and jetsam use. Unlike resident size it includes compressed and
/// Core ML / ANE-attributed pages.
private func peakFootprintBytes() -> Int {
    Int(vmInfo()?.ledger_phys_footprint_peak ?? 0)
}

private func maxResidentBytes() -> Int {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int(usage.ru_maxrss) // bytes on macOS
}

func directoryBytes(_ url: URL) -> Int {
    guard let walker = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]
    ) else { return 0 }
    var total = 0
    for case let file as URL in walker {
        let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        if values?.isRegularFile == true {
            total += values?.totalFileAllocatedSize ?? 0
        }
    }
    return total
}

// MARK: - Run

public enum ParakeetAudition {
    public static func run(arguments: [String]) async throws {
        guard let name = arguments.first, let variant = AuditionVariant(rawValue: name) else {
            print("Usage: ValidationHarness parakeet-audition <v3|ultra> [--tag name] [--fleurs-sample N]")
            exit(1)
        }
        let tag = value(after: "--tag", in: arguments) ?? name
        var options = BenchOptions()
        options.includeSenseVoice = false
        options.fleursSamplePerLanguage = value(after: "--fleurs-sample", in: arguments).flatMap(Int.init)
        let tasks = try buildBenchTasks(options: options)
        print("Parakeet audition [\(name)] — \(tasks.count) items")

        let downloaded = try await AsrModels.download(to: variant.downloadDirectory, version: variant.version)
        // Only v3 passes an explicit `to:`; FluidAudio then keeps just its
        // parent and substitutes the repo folder name, so the placeholder is
        // not where the files are.
        let directory = variant.downloadDirectory.map {
            $0.deletingLastPathComponent().appendingPathComponent(Repo.parakeetV3.folderName)
        } ?? downloaded
        print("Model directory: \(directory.path)")

        let (models, loadSeconds) = try await timed {
            try await AsrModels.load(from: directory, version: variant.version)
        }
        let manager = AsrManager(config: .default, models: models)
        let peakAfterLoad = peakFootprintBytes()
        print(String(format: "Cold load: %.2fs, peak footprint %.0f MB", loadSeconds, Double(peakAfterLoad) / 1e6))

        var firstTranscriptSeconds: Double?
        if let first = tasks.first {
            let samples = try loadSamples(from: first.audioURL)
            for attempt in 0 ..< 3 {
                let (_, seconds) = await timed { await runParakeet(manager: manager, samples: samples, language: first.language) }
                if attempt == 0 {
                    firstTranscriptSeconds = seconds
                }
            }
            print(String(format: "First transcription: %.2fs", firstTranscriptSeconds ?? 0))
        }

        var records: [AuditionRecord] = []
        for (index, task) in tasks.enumerated() {
            if index % 100 == 0 || index == tasks.count - 1 {
                print("[\(index + 1)/\(tasks.count)] \(task.id) (\(task.language)/\(task.profile))")
            }
            guard let samples = try? loadSamples(from: task.audioURL) else {
                print("  SKIP \(task.id): audio load failed")
                continue
            }
            let run = await runParakeet(manager: manager, samples: samples, language: task.language)
            records.append(AuditionRecord(
                id: task.id, language: task.language, profile: task.profile, source: task.source,
                category: task.category, reference: task.reference, transcript: run.transcript,
                wer: run.error == nil ? WER.compute(reference: task.reference, hypothesis: run.transcript) : 1.0,
                elapsedSeconds: run.elapsedSeconds, audioSeconds: Double(samples.count) / 16000,
                error: run.error
            ))
        }

        let report = AuditionReport(
            variant: name,
            generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            modelDirectory: directory.path,
            modelBytes: directoryBytes(directory),
            loadSeconds: loadSeconds,
            firstTranscriptSeconds: firstTranscriptSeconds,
            peakFootprintAfterLoadBytes: peakAfterLoad,
            peakFootprintBytes: peakFootprintBytes(),
            maxResidentBytes: maxResidentBytes(),
            records: records
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("parakeet-audition-\(tag).json")
        try encoder.encode(report).write(to: output)
        print("Report written to \(output.lastPathComponent) (\(records.filter { $0.error != nil }.count) errors)")
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    // MARK: - Report

    public static func report(arguments: [String]) throws {
        let files = arguments.filter { !$0.hasPrefix("--") }
        guard files.count >= 2 else {
            print("Usage: ValidationHarness parakeet-audition-report <baseline.json> <candidate.json> [--strip-unk]")
            exit(1)
        }
        let decoder = JSONDecoder()
        let base = try decoder.decode(AuditionReport.self, from: Data(contentsOf: URL(fileURLWithPath: files[0])))
        var candidate = try decoder.decode(AuditionReport.self, from: Data(contentsOf: URL(fileURLWithPath: files[1])))
        let leaked = candidate.records.filter { $0.transcript.contains(unknownToken) }.count
        print("Transcripts containing `\(unknownToken)`: baseline "
            + "\(base.records.filter { $0.transcript.contains(unknownToken) }.count), candidate \(leaked).\n")
        if arguments.contains("--strip-unk") {
            candidate = candidate.strippingUnknownToken()
            print("Candidate transcripts re-scored with `\(unknownToken)` removed.\n")
        }
        print(AuditionStats.markdown(base: base, candidate: candidate))
    }
}

// MARK: - Statistics

enum AuditionStats {
    struct Cell {
        var base: [Double] = []
        var candidate: [Double] = []
    }

    /// Paired per-item WER difference (candidate − base) with a seeded
    /// bootstrap 95% interval over items. An interval that contains zero
    /// means the gap is within the noise of this item set.
    static func interval(_ cell: Cell, resamples: Int = 4000) -> (mean: Double, low: Double, high: Double) {
        let diffs = zip(cell.candidate, cell.base).map { $0 - $1 }
        guard !diffs.isEmpty else { return (0, 0, 0) }
        let mean = diffs.reduce(0, +) / Double(diffs.count)
        var rng = SplitMix64(seed: 8)
        var means: [Double] = []
        means.reserveCapacity(resamples)
        for _ in 0 ..< resamples {
            var sum = 0.0
            for _ in 0 ..< diffs.count {
                sum += diffs[Int.random(in: 0 ..< diffs.count, using: &rng)]
            }
            means.append(sum / Double(diffs.count))
        }
        means.sort()
        return (mean, means[Int(Double(resamples) * 0.025)], means[Int(Double(resamples) * 0.975)])
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.2f%%", value * 100)
    }

    static func verdict(_ interval: (mean: Double, low: Double, high: Double)) -> String {
        if interval.low > 0 {
            return "worse"
        }
        if interval.high < 0 {
            return "better"
        }
        return "within noise"
    }

    static func row(_ label: String, _ cell: Cell) -> String {
        let n = cell.base.count
        guard n > 0 else { return "| \(label) | 0 | — | — | — | — | — |" }
        let baseMean = cell.base.reduce(0, +) / Double(n)
        let candidateMean = cell.candidate.reduce(0, +) / Double(n)
        let ci = interval(cell)
        return "| \(label) | \(n) | \(percent(baseMean)) | \(percent(candidateMean)) | "
            + String(format: "%+.2f", ci.mean * 100)
            + " pts | [" + String(format: "%+.2f, %+.2f", ci.low * 100, ci.high * 100) + "] | \(verdict(ci)) |"
    }

    static func markdown(base: AuditionReport, candidate: AuditionReport) -> String {
        let candidateByID = Dictionary(candidate.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var paired: [(base: AuditionRecord, candidate: AuditionRecord)] = []
        var unpaired = 0
        for record in base.records {
            if let other = candidateByID[record.id] {
                paired.append((record, other))
            } else {
                unpaired += 1
            }
        }
        let errored = paired.filter { $0.base.error != nil || $0.candidate.error != nil }.count
        let languages = ["en", "nl", "de", "fr", "es"]

        func cell(_ keep: (AuditionRecord) -> Bool) -> Cell {
            var result = Cell()
            for pair in paired where keep(pair.base) {
                result.base.append(pair.base.wer)
                result.candidate.append(pair.candidate.wer)
            }
            return result
        }

        var out: [String] = []
        let header = "| Slice | n | \(base.variant) | \(candidate.variant) | Δ (cand − base) | 95% CI | Verdict |"
        let rule = "| --- | ---: | ---: | ---: | ---: | --- | --- |"
        out.append("Paired items: \(paired.count) (unpaired \(unpaired), with an error \(errored)).\n")

        for (title, keep) in [
            ("FLEURS (real speech)", { (r: AuditionRecord) in r.source == "fleurs" }),
            ("Synthetic, clean profile", { (r: AuditionRecord) in r.source == "synthetic" && r.profile == "clean" }),
            ("Synthetic, other voices", { (r: AuditionRecord) in r.profile == "voice" }),
            (
                "Synthetic, degraded audio",
                { (r: AuditionRecord) in r.source == "synthetic" && r.profile != "clean" && r.profile != "voice" }
            )
        ] {
            out.append("### \(title)\n")
            out.append(header)
            out.append(rule)
            var languageMeans: [(Double, Double)] = []
            for language in languages {
                let c = cell { keep($0) && $0.language == language }
                out.append(row(language, c))
                if !c.base.isEmpty {
                    languageMeans.append((c.base.reduce(0, +) / Double(c.base.count), c.candidate.reduce(0, +) / Double(c.candidate.count)))
                }
            }
            if !languageMeans.isEmpty {
                let b = languageMeans.map(\.0).reduce(0, +) / Double(languageMeans.count)
                let c = languageMeans.map(\.1).reduce(0, +) / Double(languageMeans.count)
                out
                    .append("| **mean of languages** | | \(percent(b)) | \(percent(c)) | " + String(format: "%+.2f pts", (c - b) * 100) +
                        " | | |")
            }
            out.append(row("all items pooled", cell(keep)))
            out.append("")
        }

        out.append("### Per category (clean synthetic, all languages)\n")
        out.append(header)
        out.append(rule)
        let categories = Set(paired.filter { $0.base.source == "synthetic" && $0.base.profile == "clean" }.map(\.base.category)).sorted()
        for category in categories {
            out.append(row(category, cell { $0.source == "synthetic" && $0.profile == "clean" && $0.category == category }))
        }
        out.append("")

        let candidateMovers = paired.sorted { ($0.candidate.wer - $0.base.wer) > ($1.candidate.wer - $1.base.wer) }
        out.append("### Largest per-item regressions (candidate worse)\n")
        out.append("| id | lang | base WER | cand WER | reference | base | candidate |")
        out.append("| --- | --- | ---: | ---: | --- | --- | --- |")
        for pair in candidateMovers.prefix(8) where pair.candidate.wer > pair.base.wer {
            out.append(
                "| \(pair.base.id) | \(pair.base.language) | \(percent(pair.base.wer)) | \(percent(pair.candidate.wer)) | "
                    + "\(cut(pair.base.reference)) | \(cut(pair.base.transcript)) | \(cut(pair.candidate.transcript)) |"
            )
        }
        out.append("")

        let flips = paired.filter { $0.candidate.wer - $0.base.wer >= 0.2 }.count
        let gains = paired.filter { $0.base.wer - $0.candidate.wer >= 0.2 }.count
        out.append("Items where the candidate is worse by ≥20 WER points: \(flips); better by ≥20 points: \(gains).\n")

        out.append("### Latency, memory, disk\n")
        func rtf(_ report: AuditionReport) -> (rtf: Double, rtfx: Double) {
            let usable = report.records.filter { $0.error == nil }
            let elapsed = usable.map(\.elapsedSeconds).reduce(0, +)
            let audio = usable.map(\.audioSeconds).reduce(0, +)
            return (elapsed / max(audio, 0.001), audio / max(elapsed, 0.001))
        }
        func perItem(_ report: AuditionReport) -> Double {
            let usable = report.records.filter { $0.error == nil }.map(\.elapsedSeconds).sorted()
            return usable.isEmpty ? 0 : usable[usable.count / 2]
        }
        out.append("| | \(base.variant) | \(candidate.variant) |")
        out.append("| --- | ---: | ---: |")
        out.append(String(format: "| Model load (s) | %.2f | %.2f |", base.loadSeconds, candidate.loadSeconds))
        out.append(String(
            format: "| First transcription (s) | %.2f | %.2f |",
            base.firstTranscriptSeconds ?? 0,
            candidate.firstTranscriptSeconds ?? 0
        ))
        out.append(String(format: "| Warm RTF (processing / audio) | %.4f | %.4f |", rtf(base).rtf, rtf(candidate).rtf))
        out.append(String(format: "| Warm RTFx (audio / processing) | %.0f× | %.0f× |", rtf(base).rtfx, rtf(candidate).rtfx))
        out.append(String(format: "| Median per-item latency (ms) | %.0f | %.0f |", perItem(base) * 1000, perItem(candidate) * 1000))
        out.append(String(
            format: "| Peak footprint after load (MB) | %.0f | %.0f |",
            Double(base.peakFootprintAfterLoadBytes) / 1e6,
            Double(candidate.peakFootprintAfterLoadBytes) / 1e6
        ))
        out.append(String(
            format: "| Peak footprint, whole run (MB) | %.0f | %.0f |",
            Double(base.peakFootprintBytes) / 1e6,
            Double(candidate.peakFootprintBytes) / 1e6
        ))
        out.append(String(
            format: "| Peak resident, whole run (MB) | %.0f | %.0f |",
            Double(base.maxResidentBytes) / 1e6,
            Double(candidate.maxResidentBytes) / 1e6
        ))
        out.append(String(
            format: "| Model on disk (MB) | %.0f | %.0f |",
            Double(base.modelBytes) / 1e6,
            Double(candidate.modelBytes) / 1e6
        ))
        out.append("| Model directory | `\(base.modelDirectory)` | `\(candidate.modelDirectory)` |")
        return out.joined(separator: "\n")
    }

    static func cut(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
        return flat.count > 90 ? String(flat.prefix(90)) + "…" : flat
    }
}
