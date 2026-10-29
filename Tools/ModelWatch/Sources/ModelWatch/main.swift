import AVFoundation
import CoreML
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
}

/// Minimal WER copy (mirrors ValidationHarness/WER.swift, like Qwen3Bench's).
enum WER {
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ").map(String.init)
    }

    static func compute(reference: String, hypothesis: String) -> Double {
        let ref = tokens(reference)
        let hyp = tokens(hypothesis)
        if ref.isEmpty, hyp.isEmpty {
            return 0
        }
        return Double(levenshtein(ref, hyp)) / Double(max(ref.count, 1))
    }

    static func levenshtein(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty {
            return b.count
        }
        if b.isEmpty {
            return a.count
        }
        var previous = Array(0 ... b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            current[0] = i
            for j in 1 ... b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 4, ["lite", "unified", "legacy"].contains(arguments[2]) || arguments[2].hasPrefix("stream-") else {
    print("Usage: swift run -c release ModelWatch <manifest.json> <lite|unified|legacy|stream-70_7_7> <modelsDir>")
    exit(1)
}

var manifest = try JSONDecoder().decode([ManifestItem].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
if arguments.contains("--switch-test") {
    let onePerLanguage = ["en", "nl", "de", "fr", "es"].compactMap { code in manifest.first { $0.language == code } }
    manifest = Array(repeating: onePerLanguage, count: 3).flatMap(\.self)
}

let mode = arguments[2]
let autoPrompt = arguments.contains("--auto")
let primer = arguments.contains("--primer")
let reportSuffix = (autoPrompt ? "-auto" : "") + (primer ? "-primer" : "")
    + (arguments.contains("--switch-test") ? "-switches" : "")
let modelsDir = URL(fileURLWithPath: arguments[3], isDirectory: true)
let engineName = switch mode {
case "legacy": "Nemotron 3.5 Streaming Multilingual*"
case "lite": "Nemotron 3.5 Transcribe Lite*"
case "unified": "Nemotron Unified 0.6B*"
default: "Nemotron Unified 0.6B \(mode)*"
}
var slowestBufferSeconds = 0.0
print("ModelWatch — \(manifest.count) items, \(engineName)")

var transcribe: (_ samples: [Float], _ language: String) async throws -> String
var lastFinishSeconds = 0.0
var finishTimes: [Double] = []
switch mode {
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
        let language = autoPrompt ? "auto" : language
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
        let partials = PartialProbe()
        await manager.setPartialTranscriptCallback { partials.receive($0) }
        let samples = primer ? [Float](repeating: 0, count: 5600) + samples : samples
        let step = 2560 // 160 ms
        for start in stride(from: 0, to: samples.count, by: step) {
            let count = min(step, samples.count - start)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress! + start, count: count)
            }
            let t = Date()
            try await manager.appendAudio(buffer)
            try await manager.processBufferedAudio()
            slowestBufferSeconds = max(slowestBufferSeconds, Date().timeIntervalSince(t))
        }
        let t = Date()
        let text = try await manager.finish()
        lastFinishSeconds = Date().timeIntervalSince(t)
        let timings = await manager.consumeTokenTimings()
        print(
            "probe partials=\(partials.count) rewrites=\(partials.rewrites) tokens=\(timings.count) low_confidence=\(timings.filter { $0.confidence < 0.7 }.count) min_confidence=\(timings.map(\.confidence).min() ?? 1) tag=\(text.contains("<")) detected_language=\(TranscriptLanguageDetector.detect(text) ?? "nil")"
        )
        return text
    }
}

var records: [BenchRecord] = []
for (index, item) in manifest.enumerated() {
    if index % 25 == 0 || index == manifest.count - 1 {
        print("[\(index + 1)/\(manifest.count)] \(item.id) (\(item.language)/\(item.profile))")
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
            transcript: transcript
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
        format: "Final text after last buffer: median %.2f s, p90 %.2f s; slowest 160 ms buffer %.3f s",
        sorted[sorted.count / 2], sorted[sorted.count * 9 / 10], slowestBufferSeconds
    ))
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("modelwatch-\(mode)\(reportSuffix)-report.json")
try encoder.encode(records).write(to: outputURL)
print("Report written to \(outputURL.path)")

final class PartialProbe: Sendable {
    private let state = Mutex((text: "", count: 0, rewrites: 0))
    var count: Int {
        state.withLock { $0.count }
    }

    var rewrites: Int {
        state.withLock { $0.rewrites }
    }

    func receive(_ text: String) {
        state.withLock {
            if !text.hasPrefix($0.text) {
                $0.rewrites += 1
            }
            $0.text = text
            $0.count += 1
        }
    }
}
