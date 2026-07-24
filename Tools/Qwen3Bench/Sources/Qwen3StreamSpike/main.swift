import AVFoundation
import Foundation
import Qwen3ASR

// M47 owner-directed spike (2026-07-24): is speech-swift's Qwen3ASR
// `StreamingASR` reliable enough on real dictation-length audio to justify
// adopting Qwen3-1.7B-8bit as a 6th engine? Same discipline M40/M41 used for
// Voxtral/Parakeet-Unified: real audio, real timing, a clear go/no-go — not
// a plan-on-paper.
//
// `StreamingASR.transcribeStream(audio:...)` takes the WHOLE audio array up
// front (no incremental append API like EchoNode's own
// StreamingTranscriptionEngine.appendSamples) — it VAD-segments internally
// and periodically re-transcribes the growing in-progress segment (capped at
// `maxSegmentDuration`, default 10s, which force-splits so re-transcription
// cost is bounded). Feeding it a full known recording and timestamping each
// yielded segment against wall-clock-since-start is the fair simulation of
// "how would this feel live" — the same technique lets us catch the failure
// modes M40's Voxtral spike found (slow first-partial, mid-utterance hangs,
// duplication) without needing a real microphone.

func loadSamples(url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
    else { throw NSError(domain: "spike", code: 1) }
    if file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1 {
        try file.read(into: buffer)
    } else {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "spike", code: 2)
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

func runSpike(label: String, audioPath: String, language: String) async throws {
    print("\n========== \(label) ==========")
    let samples = try loadSamples(url: URL(fileURLWithPath: audioPath))
    let duration = Double(samples.count) / 16000.0
    print("Audio: \(audioPath) — \(String(format: "%.1f", duration))s")

    print("Loading Qwen3-ASR 1.7B-8bit + Silero VAD (MLX)...")
    let streaming = try await StreamingASR.fromPretrained(asrModelId: "aufklarer/Qwen3-ASR-0.6B-MLX-8bit")
    print("Ready.")

    let config = StreamingASRConfig(
        maxSegmentDuration: 10.0, language: language, maxTokens: 448,
        emitPartialResults: true, partialResultInterval: 1.0
    )

    let start = Date()
    var firstPartialLatency: Double?
    var segmentCount = 0
    var finalTexts: [String] = []
    var lastSegmentIndex = -1
    var duplicateFinals = 0

    do {
        for try await segment in streaming.transcribeStream(audio: samples, sampleRate: 16000, config: config) {
            let elapsed = Date().timeIntervalSince(start)
            if firstPartialLatency == nil {
                firstPartialLatency = elapsed
            }
            segmentCount += 1
            let kind = segment.isFinal ? "FINAL" : "partial"
            print(String(
                format: "  [%6.2fs elapsed] seg#%d %@ [%.1f-%.1f]: %@",
                elapsed,
                segment.segmentIndex,
                kind,
                segment.startTime,
                segment.endTime,
                segment.text
            ))
            if segment.isFinal {
                if segment.segmentIndex == lastSegmentIndex {
                    duplicateFinals += 1
                }
                lastSegmentIndex = segment.segmentIndex
                finalTexts.append(segment.text)
            }
        }
    } catch {
        print("STREAM ERROR: \(error)")
    }

    let totalWall = Date().timeIntervalSince(start)
    print("\n--- Summary: \(label) ---")
    print(
        "Total wall time: \(String(format: "%.2f", totalWall))s for \(String(format: "%.1f", duration))s audio (real-time factor \(String(format: "%.2f", totalWall / duration))x)"
    )
    print("Time to first partial: \(firstPartialLatency.map { String(format: "%.2fs", $0) } ?? "NEVER")")
    print("Segments yielded: \(segmentCount), finals: \(finalTexts.count), duplicate final indices: \(duplicateFinals)")
    print("Concatenated final transcript:")
    print("  " + finalTexts.joined(separator: " "))
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("Usage: swift run -c release Qwen3StreamSpike <en.wav> [nl.wav]")
    exit(1)
}

try await runSpike(label: "English long-form (~1 min)", audioPath: arguments[1], language: "en")
if arguments.count >= 3 {
    try await runSpike(label: "Dutch long-form (~1 min)", audioPath: arguments[2], language: "nl")
}
