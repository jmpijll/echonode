import AVFoundation
import CoreML
import Darwin
import FluidAudio
import Foundation
import Synchronization

// Candidate-model columns — see Package.swift. Reads a manifest JSON produced by
// the main harness's `export-manifest` mode, runs every item through the chosen
// candidate, and writes modelwatch-<mode>-report.json in the bench-report.json
// record shape. Results: docs/research/2026-10-nemotron-models.md.
//
// Usage: swift run -c release ModelWatch <manifest.json> <lite|unified|legacy|stream-70_7_7|stream-70_13_13> <modelsDir>
//   Use a scratch <modelsDir>, not the app's model cache.
//   lite:    <modelsDir>/nemotron-3.5-transcribe-lite-coreml laid out like the HF repo
//            (coreml/lite_*_w48.mlmodelc, assets/); English-trained CTC head, no language input
//   unified: FluidAudio downloads nemotron-labs-unified-asr-0.6b-coreml into <modelsDir>;
//            the item's language is passed as the prompt
//   stream-<left_chunk_right>: Unified's streaming encoder, fed 160 ms buffers like a live
//            microphone; reports the final transcript and how long finish() took after the last buffer

struct ManifestItem: Codable {
    let id: String
    let audio: String
    let language: String
    let profile: String
    let source: String
    let reference: String
}

struct BenchRecord: Codable {
    let engine: String
    let id: String
    let language: String
    let profile: String
    let source: String
    let wer: Double
    let elapsedSeconds: Double
    let audioSeconds: Double
    let transcript: String
    var error: String?
    var streaming: StreamingTrace?
    var experiment: AutoLockMetrics?
}

let arguments = CommandLine.arguments
guard arguments.count >= 4,
      ["lite", "unified", "legacy", "cohere-nano", "phonon"].contains(arguments[2]) || arguments[2].hasPrefix("stream-") else {
    print("Usage: swift run -c release ModelWatch <manifest.json> <lite|unified|legacy|cohere-nano|phonon|stream-70_7_7> <modelsDir>")
    exit(1)
}

var manifest = try JSONDecoder().decode([ManifestItem].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
if arguments.contains("--switch-test") {
    let onePerLanguage = ["en", "nl", "de", "fr", "es"].compactMap { code in manifest.first { $0.language == code } }
    manifest = Array(repeating: onePerLanguage, count: 3).flatMap(\.self)
}

let mode = arguments[2]
if arguments.contains("--lock") || arguments.contains("--final-replay") {
    guard mode == "stream-70_7_7" else {
        print("Auto-policy experiments use the app's stream-70_7_7 configuration")
        exit(1)
    }
}

if ["cohere-nano", "phonon"].contains(mode),
   ["--realtime", "--trace", "--primer", "--prefix-handoff"].contains(where: arguments.contains) {
    print("Streaming flags require a streaming model")
    exit(1)
}

let autoPrompt = arguments.contains("--auto")
let primer = arguments.contains("--primer")
let tracePartials = arguments.contains("--trace")
var lastTrace: StreamingTrace?
var lastExperiment: AutoLockMetrics?
let lockConfiguration = AutoLockConfiguration(arguments: arguments)
var reportSuffix = (autoPrompt ? "-auto" : "") + (primer ? "-primer" : "")
    + (arguments.contains("--switch-test") ? "-switches" : "")
    + (arguments.contains("--lock") ? "-lock" : "")
    + (arguments.contains("--prefix-handoff") ? "-prefix" : "")
    + (arguments.contains("--final-replay") ? "-final-replay" : "")
if let index = arguments.firstIndex(of: "--label"), index + 1 < arguments.count {
    let label = arguments[index + 1]
    guard label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { exit(1) }
    reportSuffix += "-" + label
}

let modelsDir = URL(fileURLWithPath: arguments[3], isDirectory: true)
let engineName = switch mode {
case "legacy": "Nemotron 3.5 Streaming Multilingual*"
case "lite": "Nemotron 3.5 Transcribe Lite*"
case "cohere-nano": "Cohere Transcribe 2 Nano*"
case "phonon": "Phonon 2.5*"
case "unified": "Nemotron Unified 0.6B*"
default: "Nemotron Unified 0.6B \(mode)*"
}
if arguments.contains("--download-only") {
    guard mode == "unified" || mode.hasPrefix("stream-") else {
        print("--download-only fetches Nemotron Unified models. Supply local weights for " + mode + ".")
        exit(1)
    }
    let directory = modelsDir.appendingPathComponent(Repo.nemotronUnified.folderName)
    if !NemotronUnified.isComplete(directory) {
        try await ModelHub.download(
            .nemotronUnified, subdirectory: "coreml", to: directory.deletingLastPathComponent(),
            shouldSkip: { path in
                !path.split(separator: "/").contains { NemotronUnified.requiredFiles.contains(String($0)) }
            }
        )
    }
    print("Unified cache complete: \(NemotronUnified.isComplete(directory))")
    exit(NemotronUnified.isComplete(directory) ? 0 : 2)
}

var slowestBufferSeconds = 0.0
print("ModelWatch — \(manifest.count) items, \(engineName)")

var transcribe: (_ samples: [Float], _ language: String) async throws -> String
var lastFinishSeconds = 0.0
var finishTimes: [Double] = []
switch mode {
case "cohere-nano":
    let models = try await CoherePipeline.loadModels(
        encoderDir: modelsDir, decoderDir: modelsDir, vocabDir: modelsDir, model: .transcribe2Nano
    )
    let pipeline = CoherePipeline()
    transcribe = { samples, code in
        let language = CohereAsrConfig.Language(rawValue: code)
        guard autoPrompt || language != nil else {
            throw NSError(domain: "bench", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unsupported Cohere language: " + code])
        }
        let result = try await pipeline.transcribeLong(audio: samples, models: models, language: autoPrompt ? nil : language)
        guard result.cappedWindows == 0 else {
            throw NSError(domain: "bench", code: 4, userInfo: [NSLocalizedDescriptionKey: "Cohere exhausted its decoder window"])
        }
        return result.text
    }
case "phonon":
    let models = try AsrModels.loadLocal(from: modelsDir, version: .phonon25)
    let manager = AsrManager(config: .default, models: models)
    transcribe = { samples, code in
        var state = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
        return try await manager.transcribe(samples, decoderState: &state, language: autoPrompt ? nil : Language(rawValue: code)).text
    }
case "legacy":
    // Cached reference for the before/after Auto comparison. Mirrors the old
    // app's 1120 ms tier, 350 ms primer and generic leaked-token filter.
    let directory = modelsDir.appending(path: Repo.nemotronMultilingual.folderName + "/multilingual/1120ms")
    let shared = try await StreamingNemotronMultilingualAsrManager.preloadShared(from: directory)
    let manager = StreamingNemotronMultilingualAsrManager()
    try await manager.loadFromShared(shared)
    transcribe = { samples, language in
        await manager.setLanguage(autoPrompt ? nil : language)
        await manager.reset()
        _ = try await manager.process(samples: [Float](repeating: 0, count: 5600))
        for start in stride(from: 0, to: samples.count, by: 2560) {
            _ = try await manager.process(samples: Array(samples[start ..< min(start + 2560, samples.count)]))
        }
        let (text, _) = try await manager.finishWithTokenTimings()
        return text.replacingOccurrences(of: "<[^<>\\s]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
case "lite":
    let loadStart = Date()
    let models = try NemotronTranscribeLiteModels.load(
        from: modelsDir.appendingPathComponent("nemotron-3.5-transcribe-lite-coreml", isDirectory: true)
    )
    let manager = NemotronTranscribeLiteManager(models: models)
    try await manager.warmup()
    print("Loaded + warmed in \(String(format: "%.1f", Date().timeIntervalSince(loadStart))) s")
    transcribe = { samples, _ in try await manager.transcribe(audio: samples).text }
case "unified":
    var managers: [String: UnifiedAsrManager] = [:]
    transcribe = { samples, language in
        if managers[language] == nil {
            guard let lang = NemotronUnifiedLanguage(rawValue: language) else {
                throw NSError(domain: "bench", code: 3, userInfo: [NSLocalizedDescriptionKey: "no prompt for \(language)"])
            }
            let loadStart = Date()
            let manager = UnifiedAsrManager(config: UnifiedConfig(family: .nemotronMultilingual(lang)))
            try await manager.loadModels(to: modelsDir)
            _ = try await manager.transcribe([Float](repeating: 0, count: 16000))
            print("Loaded \(language) + warmed in \(String(format: "%.1f", Date().timeIntervalSince(loadStart))) s")
            managers[language] = manager
        }
        return try await managers[language]!.transcribe(samples)
    }
default:
    let frames = mode.dropFirst("stream-".count).split(separator: "_").compactMap { Int($0) }
    guard frames.count == 3 else {
        print("stream mode needs left_chunk_right frames, e.g. stream-70_7_7")
        exit(1)
    }
    var current: (String, StreamingUnifiedAsrManager)?
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    transcribe = { samples, language in
        let overrideIndex = arguments.firstIndex(of: "--prompt-language")
        let override = overrideIndex.flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let language = autoPrompt ? "auto" : (override ?? language)
        if current?.0 != language {
            let switching = Date()
            let previous = current?.1
            guard let lang = NemotronUnifiedLanguage(rawValue: language) else {
                throw NSError(domain: "bench", code: 3, userInfo: [NSLocalizedDescriptionKey: "no prompt for \(language)"])
            }
            let loadStart = Date()
            let manager = StreamingUnifiedAsrManager(config: UnifiedConfig(
                leftFrames: frames[0], chunkFrames: frames[1], rightFrames: frames[2],
                family: .nemotronMultilingual(lang)
            ))
            try await manager.loadModels(from: modelsDir.appendingPathComponent(Repo.nemotronUnified.folderName))
            await previous?.cleanup()
            print(
                "Loaded \(language) in \(String(format: "%.3f", Date().timeIntervalSince(loadStart))) s; switch_total_seconds=\(Date().timeIntervalSince(switching))"
            )
            current = (language, manager)
        }
        let manager = current!.1
        try await manager.reset()
        let partials = PartialProbe(tracing: tracePartials)
        await manager.setPartialTranscriptCallback { partials.receive($0) }
        let samples = primer ? [Float](repeating: 0, count: 5600) + samples : samples
        let step = 2560 // 160 ms
        let captureStart = Date()
        partials.startCaptureClock(captureStart)
        for start in stride(from: 0, to: samples.count, by: step) {
            let count = min(step, samples.count - start)
            if arguments.contains("--realtime") {
                let arrival = max(0, Double(start + count) / 16000 - (primer ? 0.35 : 0))
                let remaining = arrival - Date().timeIntervalSince(captureStart)
                if remaining > 0 {
                    try await Task.sleep(for: .seconds(remaining))
                }
            }
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress! + start, count: count)
            }
            partials.setAudioSeconds(Double(start + count) / 16000 - (primer ? 0.35 : 0))
            let t = Date()
            try await manager.appendAudio(buffer)
            try await manager.processBufferedAudio()
            let workSeconds = Date().timeIntervalSince(t)
            slowestBufferSeconds = max(slowestBufferSeconds, workSeconds)
            partials.recordWork(seconds: workSeconds, audioSeconds: max(0, Double(start + count) / 16000 - (primer ? 0.35 : 0)))
        }
        let t = Date()
        let text = try await manager.finish()
        lastFinishSeconds = Date().timeIntervalSince(t)
        partials.receive(text, final: true)
        lastTrace = partials.trace(
            finishSeconds: lastFinishSeconds,
            realTimeReleaseSeconds: arguments.contains("--realtime")
                ? max(0, Date().timeIntervalSince(captureStart) - Double(samples.count) / 16000 + (primer ? 0.35 : 0)) : nil
        )
        let timings = await manager.consumeTokenTimings()
        print(
            "probe partials=\(partials.count) rewrites=\(partials.rewrites) tokens=\(timings.count) low_confidence=\(timings.filter { $0.confidence < 0.7 }.count) min_confidence=\(timings.map(\.confidence).min() ?? 1) tag=\(text.contains("<")) detected_language=\(TranscriptLanguageDetector.detect(text) ?? "nil")"
        )
        return text
    }
}

if arguments.contains("--lock") {
    let experiment = AutoLockExperiment(
        directory: modelsDir.appendingPathComponent(Repo.nemotronUnified.folderName), configuration: lockConfiguration
    )
    transcribe = { samples, _ in
        let (text, trace, metrics) = try await experiment.run(samples)
        lastTrace = trace
        lastFinishSeconds = trace.finishSeconds
        lastExperiment = metrics
        return text
    }
}

if arguments.contains("--final-replay") {
    let experiment = FinalReplayExperiment(directory: modelsDir.appendingPathComponent(Repo.nemotronUnified.folderName))
    transcribe = { samples, _ in
        let (text, trace) = try await experiment.run(samples, realTime: arguments.contains("--realtime"))
        lastTrace = trace
        lastFinishSeconds = trace.finishSeconds
        return text
    }
}

var records: [BenchRecord] = []
for (index, item) in manifest.enumerated() {
    if index % 25 == 0 || index == manifest.count - 1 {
        print("[\(index + 1)/\(manifest.count)] \(item.id) (\(item.language)/\(item.profile))")
        fflush(nil)
    }
    do {
        let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: item.audio))
        let start = Date()
        let transcript = try await transcribe(samples, item.language)
        if mode.hasPrefix("stream-") {
            finishTimes.append(lastFinishSeconds)
        }
        records.append(BenchRecord(
            engine: engineName, id: item.id, language: item.language, profile: item.profile,
            source: item.source, wer: WER.compute(reference: item.reference, hypothesis: transcript),
            elapsedSeconds: Date().timeIntervalSince(start), audioSeconds: Double(samples.count) / 16000,
            transcript: transcript, streaming: lastTrace, experiment: lastExperiment
        ))
    } catch {
        records.append(BenchRecord(
            engine: engineName, id: item.id, language: item.language, profile: item.profile,
            source: item.source, wer: 1.0, elapsedSeconds: 0, audioSeconds: 0, transcript: "", error: "\(error)"
        ))
    }
}

var sums: [String: (Double, Int)] = [:]
for record in records where record.error == nil {
    let key = "\(record.engine)|\(record.language)|\(record.profile)"
    let entry = sums[key] ?? (0, 0)
    sums[key] = (entry.0 + record.wer, entry.1 + 1)
}

print("\n| Engine | Language | Profile | Mean WER | Items |")
print("| --- | --- | --- | --- | --- |")
for (key, value) in sums.sorted(by: { $0.key < $1.key }) {
    let parts = key.split(separator: "|")
    print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) | \(value.1) |")
}

let failures = records.filter { $0.error != nil }
if !failures.isEmpty {
    print("\n\(failures.count) items failed; first: \(failures[0].id): \(failures[0].error ?? "")")
}

let audio = records.reduce(0) { $0 + $1.audioSeconds }
let compute = records.reduce(0) { $0 + $1.elapsedSeconds }
print(String(format: "RTFx over all items: %.0fx (%.0f s audio in %.1f s)", audio / max(compute, 0.001), audio, compute))

if !finishTimes.isEmpty {
    let sorted = finishTimes.sorted()
    print(String(
        format: "Final text after last buffer: median %.2f s, p90 %.2f s",
        sorted[sorted.count / 2], sorted[sorted.count * 9 / 10]
    ))
    if slowestBufferSeconds > 0 {
        print(String(format: "Slowest 160 ms buffer: %.3f s", slowestBufferSeconds))
    }
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("modelwatch-\(mode)\(reportSuffix)-report.json")
try encoder.encode(records).write(to: outputURL)
print("Report written to \(outputURL.path)")

if !failures.isEmpty {
    exit(2)
}
