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

extension AuditionReport {
    /// The report with `<unk>` removed from every transcript and each item's
    /// WER recomputed, i.e. what an app that filters the token would score.
    func strippingUnknownToken() -> AuditionReport {
        let cleaned = records.map { record -> AuditionRecord in
            let text = UnknownTokenFilter.strip(record.transcript)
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

    func resolveDirectory() async throws -> URL {
        let folder = self == .v3 ? Repo.parakeetV3.folderName : Repo.parakeetUltra.folderName
        if ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"] != nil {
            return whisperModelsRoot.appendingPathComponent(folder)
        }
        let placeholder = self == .v3 ? appSupportDir.appending(path: "Models/parakeet", directoryHint: .notDirectory) : nil
        let downloaded = try await AsrModels.download(to: placeholder, version: version)
        return placeholder?.deletingLastPathComponent().appendingPathComponent(folder) ?? downloaded
    }

    func loadModels(from directory: URL) async throws -> AsrModels {
        if ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"] != nil {
            return try AsrModels.loadLocal(from: directory, version: version)
        }
        return try await AsrModels.load(from: directory, version: version)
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
func peakFootprintBytes() -> Int {
    Int(vmInfo()?.ledger_phys_footprint_peak ?? 0)
}

func maxResidentBytes() -> Int {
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

        let directory = try await variant.resolveDirectory()
        print("Model directory: \(directory.path)")

        let (models, loadSeconds) = try await timed {
            try await variant.loadModels(from: directory)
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
        let leaked = candidate.records.filter { $0.transcript.contains(UnknownTokenFilter.marker) }.count
        print("Transcripts containing `\(UnknownTokenFilter.marker)`: baseline "
            + "\(base.records.filter { $0.transcript.contains(UnknownTokenFilter.marker) }.count), candidate \(leaked).\n")
        if arguments.contains("--strip-unk") {
            candidate = candidate.strippingUnknownToken()
            print("Candidate transcripts re-scored with `\(UnknownTokenFilter.marker)` removed.\n")
        }
        print(AuditionStats.markdown(base: base, candidate: candidate))
    }
}
