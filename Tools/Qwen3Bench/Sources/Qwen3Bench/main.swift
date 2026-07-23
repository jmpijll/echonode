import AVFoundation
import Foundation
import Qwen3ASR

// Qwen3-ASR benchmark column (M46) — see Package.swift for why this lives in
// its own package. Reads a manifest JSON (array of {audio, language,
// reference}) produced by the main harness's `export-manifest` mode, runs
// every item through Qwen3-ASR, and writes qwen3-report.json with the same
// record shape as bench-report.json so the columns merge trivially.
//
// Usage: swift run -c release Qwen3Bench <manifest.json> [modelId]
//   default modelId: aufklarer/Qwen3-ASR-0.6B-MLX-4bit (~0.5 GB)
//   larger variant:  aufklarer/Qwen3-ASR-1.7B-MLX-8bit (~1.8 GB)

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
    let transcript: String
    var error: String?
}

/// Minimal WER copy (mirrors ValidationHarness/WER.swift — kept as a small
/// duplicate rather than a shared target across two SPM package graphs, the
/// same "three similar lines beat a premature abstraction" rule as ADR 0006).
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

func loadSamples(url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
    else { throw NSError(domain: "qwen3bench", code: 1) }
    if file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1 {
        try file.read(into: buffer)
    } else {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "qwen3bench", code: 2)
        }
        let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: input)
        var conversionError: NSError?
        converter.convert(to: buffer, error: &conversionError) { _, status in
            status.pointee = .haveData
            return input
        }
        if let conversionError {
            throw conversionError
        }
    }
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("Usage: swift run -c release Qwen3Bench <manifest.json> [modelId]")
    exit(1)
}

let manifestURL = URL(fileURLWithPath: arguments[1])
let modelId = arguments.count >= 3 ? arguments[2] : Qwen3ASRModel.defaultModelId

let manifest = try JSONDecoder().decode([ManifestItem].self, from: Data(contentsOf: manifestURL))
print("Qwen3Bench — \(manifest.count) items, model \(modelId)")

let model = try await Qwen3ASRModel.fromPretrained(modelId: modelId) { progress, status in
    if progress == 0 || Int(progress * 100) % 25 == 0 {
        print("  [\(Int(progress * 100))%] \(status)")
    }
}

print("Model ready.")

var records: [BenchRecord] = []
for (index, item) in manifest.enumerated() {
    if index % 25 == 0 || index == manifest.count - 1 {
        print("[\(index + 1)/\(manifest.count)] \(item.id) (\(item.language)/\(item.profile))")
    }
    do {
        let samples = try loadSamples(url: URL(fileURLWithPath: item.audio))
        let start = Date()
        let transcript = model.transcribe(audio: samples, sampleRate: 16000, language: item.language)
        let elapsed = Date().timeIntervalSince(start)
        records.append(BenchRecord(
            engine: "Qwen3-ASR*", id: item.id, language: item.language, profile: item.profile,
            source: item.source, wer: WER.compute(reference: item.reference, hypothesis: transcript),
            elapsedSeconds: elapsed, transcript: transcript
        ))
    } catch {
        records.append(BenchRecord(
            engine: "Qwen3-ASR*", id: item.id, language: item.language, profile: item.profile,
            source: item.source, wer: 1.0, elapsedSeconds: 0, transcript: "", error: "\(error)"
        ))
    }
}

var sums: [String: (Double, Int)] = [:]
for r in records where r.error == nil {
    let key = "\(r.engine)|\(r.language)|\(r.profile)"
    let entry = sums[key] ?? (0, 0)
    sums[key] = (entry.0 + r.wer, entry.1 + 1)
}

print("\n| Engine | Language | Profile | Mean WER |")
print("| --- | --- | --- | --- |")
for (key, value) in sums.sorted(by: { $0.key < $1.key }) {
    let parts = key.split(separator: "|")
    print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) |")
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("qwen3-report.json")
try encoder.encode(records).write(to: outputURL)
print("\nReport written to \(outputURL.path)")
