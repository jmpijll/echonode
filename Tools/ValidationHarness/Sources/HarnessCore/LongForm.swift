import FluidAudio
import Foundation

// Long-dictation check for a Parakeet version: 1–3 minute recordings built
// from FLEURS clips, transcribed through the path the app uses for a long
// dictation (`AsrManager.transcribe(_:decoderState:language:)` on the whole
// sample array, which FluidAudio splits into ~15 s windows), one version per
// process so peak memory is attributable.
//
//   ValidationHarness longform <v3|ultra> [--tag name] [--per-language N]
//   ValidationHarness longform-report <baseline.json> <candidate.json> [--strip-unk]
//
// Each recording is built twice from the same clips: `gap` joins them with
// 0.5–1 s of near-silence (a dictation with pauses) and `tight` butts them
// together (no pause for FluidAudio to place a window edge in). Every clip is
// also transcribed alone, so damage added by the windowing shows up as
// errors the long recording has and the same clips on their own do not.

public struct LongFormClip: Codable {
    let id: String
    let startSeconds: Double
    let endSeconds: Double
    let reference: String
    /// The clip transcribed on its own, filled in after the long pass.
    var aloneTranscript: String
    /// Why that control transcription is missing, if it is; the clip is then
    /// left out of every comparison against the long recording.
    var aloneError: String?
}

public struct LongFormRecord: Codable {
    let id: String
    let language: String
    let condition: String
    let audioSeconds: Double
    let elapsedSeconds: Double
    var clips: [LongFormClip]
    let transcript: String
    var error: String?

    var reference: String {
        clips.map(\.reference).joined(separator: " ")
    }
}

public struct LongFormReport: Codable {
    let variant: String
    let generatedAtISO8601: String
    let modelDirectory: String
    let modelBytes: Int
    let loadSeconds: Double
    let peakFootprintAfterLoadBytes: Int
    /// High-water marks once every long recording is done, before the
    /// single-clip control pass starts.
    let peakFootprintAfterLongFormBytes: Int
    let maxResidentAfterLongFormBytes: Int
    let records: [LongFormRecord]
}

/// Which clips make up which recording, and the gaps between them.
enum LongFormCorpus {
    static let sampleRate = 16000
    static let targetSeconds: [Double] = [60, 75, 90, 105, 120, 135, 150, 165]
    static let maximumSeconds = 180.0
    static let minimumSeconds = 60.0
    static let conditions = ["gap", "tight"]

    struct Plan {
        let id: String
        let language: String
        let clips: [FleursItem]
    }

    /// Greedy deterministic grouping of a language's FLEURS clips into
    /// recordings of 1–3 minutes. A clip belongs to one recording only.
    static func plans(language: String, limit: Int?, durations: (FleursItem) -> Double) throws -> [Plan] {
        var clips = try Fleurs.manifest(language: language, sample: nil)
        var rng = SplitMix64(seed: 35 &+ UInt64(language.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }))
        clips.shuffle(using: &rng)
        var plans: [Plan] = []
        var cursor = 0
        while cursor < clips.count, limit.map({ plans.count < $0 }) ?? true {
            let target = targetSeconds[plans.count % targetSeconds.count]
            var group: [FleursItem] = []
            var total = 0.0
            while cursor < clips.count, total < target {
                let length = durations(clips[cursor]) + 0.75
                if !group.isEmpty, total + length > maximumSeconds {
                    break
                }
                group.append(clips[cursor])
                total += length
                cursor += 1
            }
            guard total >= minimumSeconds else { break }
            plans.append(Plan(id: "\(language)-long-\(String(format: "%02d", plans.count + 1))", language: language, clips: group))
        }
        return plans
    }

    /// Joins the clips for one condition. Gap lengths and the noise in them
    /// come from a generator seeded by the recording, so a re-run rebuilds
    /// byte-identical audio.
    static func assemble(
        _ plan: Plan, condition: String, samples: [[Float]]
    ) -> (audio: [Float], clips: [LongFormClip]) {
        var rng = SplitMix64(seed: 3535 &+ UInt64(plan.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }))
        var audio: [Float] = []
        var spans: [LongFormClip] = []
        for (index, clip) in plan.clips.enumerated() {
            if index > 0 {
                let gapSeconds = condition == "gap" ? Double.random(in: 0.5 ... 1.0, using: &rng) : 0
                audio.append(contentsOf: (0 ..< Int(gapSeconds * Double(sampleRate))).map { _ in
                    Float.random(in: -0.0005 ... 0.0005, using: &rng)
                })
            }
            let start = Double(audio.count) / Double(sampleRate)
            audio.append(contentsOf: samples[index])
            spans.append(LongFormClip(
                id: clip.id, startSeconds: start, endSeconds: Double(audio.count) / Double(sampleRate),
                reference: clip.reference, aloneTranscript: "", aloneError: nil
            ))
        }
        return (audio, spans)
    }
}

public enum LongForm {
    public static func run(arguments: [String]) async throws {
        guard let name = arguments.first, let variant = AuditionVariant(rawValue: name) else {
            print("Usage: ValidationHarness longform <v3|ultra> [--tag name] [--per-language N]")
            exit(1)
        }
        let tag = flagValue("--tag", in: arguments) ?? name
        let perLanguage = flagValue("--per-language", in: arguments).flatMap(Int.init) ?? 30

        var plans: [LongFormCorpus.Plan] = []
        for language in ["en", "nl", "de", "fr", "es"] {
            plans += try LongFormCorpus.plans(language: language, limit: perLanguage) { item in
                (try? loadSamples(from: item.audioURL)).map { Double($0.count) / Double(LongFormCorpus.sampleRate) } ?? 0
            }
        }
        guard !plans.isEmpty else {
            print("No FLEURS clips found; run `ValidationHarness fetch-fleurs` first.")
            exit(1)
        }
        let recordings = plans.count * LongFormCorpus.conditions.count
        print("Long-form [\(name)] — \(plans.count) recordings × \(LongFormCorpus.conditions.count) conditions")

        let downloaded = try await AsrModels.download(to: variant.downloadDirectory, version: variant.version)
        let directory = variant.downloadDirectory.map {
            $0.deletingLastPathComponent().appendingPathComponent(Repo.parakeetV3.folderName)
        } ?? downloaded
        let (models, loadSeconds) = try await timed {
            try await AsrModels.load(from: directory, version: variant.version)
        }
        let manager = AsrManager(config: .default, models: models)
        let peakAfterLoad = peakFootprintBytes()
        print(String(format: "Cold load: %.2fs, peak footprint %.0f MB", loadSeconds, Double(peakAfterLoad) / 1e6))

        // Untimed warm-up on the first recording so the Neural Engine compile
        // is not charged to it.
        if let first = plans.first {
            let samples = try first.clips.map { try loadSamples(from: $0.audioURL) }
            let built = LongFormCorpus.assemble(first, condition: "gap", samples: samples)
            _ = await runParakeet(manager: manager, samples: built.audio, language: first.language)
        }

        var records: [LongFormRecord] = []
        for (planIndex, plan) in plans.enumerated() {
            let samples = try plan.clips.map { try loadSamples(from: $0.audioURL) }
            for condition in LongFormCorpus.conditions {
                let built = LongFormCorpus.assemble(plan, condition: condition, samples: samples)
                let run = await runParakeet(manager: manager, samples: built.audio, language: plan.language)
                records.append(LongFormRecord(
                    id: "\(plan.id)-\(condition)", language: plan.language, condition: condition,
                    audioSeconds: Double(built.audio.count) / Double(LongFormCorpus.sampleRate),
                    elapsedSeconds: run.elapsedSeconds, clips: built.clips, transcript: run.transcript, error: run.error
                ))
            }
            if planIndex % 10 == 0 || planIndex == plans.count - 1 {
                print("[\(records.count)/\(recordings)] \(plan.id)")
            }
        }
        let peakAfterLongForm = peakFootprintBytes()
        let residentAfterLongForm = maxResidentBytes()

        print("Single-clip control pass…")
        var alone: [String: EngineRun] = [:]
        for clip in plans.flatMap(\.clips) {
            guard let samples = try? loadSamples(from: clip.audioURL) else {
                var failed = EngineRun(engine: "Parakeet")
                failed.error = "audio load failed"
                alone[clip.id] = failed
                continue
            }
            alone[clip.id] = await runParakeet(manager: manager, samples: samples, language: clip.language)
        }
        var failedControls = 0
        for index in records.indices {
            for clipIndex in records[index].clips.indices {
                let run = alone[records[index].clips[clipIndex].id]
                records[index].clips[clipIndex].aloneTranscript = run?.transcript ?? ""
                records[index].clips[clipIndex].aloneError = run == nil ? "no control transcription" : run?.error
                failedControls += records[index].clips[clipIndex].aloneError == nil ? 0 : 1
            }
        }
        print("Single-clip control: \(failedControls) clip occurrences without a usable transcription")

        let report = LongFormReport(
            variant: name, generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            modelDirectory: directory.path, modelBytes: directoryBytes(directory), loadSeconds: loadSeconds,
            peakFootprintAfterLoadBytes: peakAfterLoad, peakFootprintAfterLongFormBytes: peakAfterLongForm,
            maxResidentAfterLongFormBytes: residentAfterLongForm, records: records
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("longform-\(tag).json")
        try encoder.encode(report).write(to: output)
        print("Report written to \(output.lastPathComponent) (\(records.filter { $0.error != nil }.count) errors)")
    }

    private static func flagValue(_ flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    public static func report(arguments: [String]) throws {
        let files = arguments.enumerated()
            .filter { !$0.element.hasPrefix("--") && ($0.offset == 0 || arguments[$0.offset - 1] != "--events") }.map(\.element)
        guard files.count >= 2 else {
            print("Usage: ValidationHarness longform-report <baseline.json> <candidate.json> [--strip-unk] [--events N]")
            exit(1)
        }
        let decoder = JSONDecoder()
        let base = try decoder.decode(LongFormReport.self, from: Data(contentsOf: URL(fileURLWithPath: files[0])))
        let candidate = try decoder.decode(LongFormReport.self, from: Data(contentsOf: URL(fileURLWithPath: files[1])))
        let limit = flagValue("--events", in: arguments).flatMap(Int.init) ?? 12
        print(LongFormStats.markdown(
            base: base, candidate: candidate, stripUnknown: arguments.contains("--strip-unk"), eventLimit: limit
        ))
    }
}
