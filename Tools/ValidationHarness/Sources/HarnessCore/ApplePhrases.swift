import AVFoundation
import Foundation
import Speech

/// `apple-phrases`: dumps every result `DictationTranscriber` emits for a
/// multi-sentence clip with pauses, through the batch (file) and streaming
/// (buffer sequence) adapters, then prints what the last-result-only and
/// accumulating assemblies each return.
func runApplePhrasesProbe() async throws {
    let sentences = [
        "The first sentence is about the weather today.",
        "After a long pause comes a second sentence about lunch.",
        "And finally there is a third sentence to close it out."
    ]
    var samples: [Float] = []
    for sentence in sentences + sentences + sentences + sentences {
        samples += try synthesize(text: sentence, voice: "Samantha", trailingSilenceSeconds: 3.5)
    }
    print("clip: \(String(format: "%.1f", Double(samples.count) / sampleRate))s")
    let locale = await supportedAppleLocale(for: "en")

    for mode in ["batch", "batch-preset", "streaming"] {
        let streaming = mode == "streaming"
        let transcriber = mode == "batch-preset"
            ? DictationTranscriber(locale: locale, preset: .shortDictation)
            : DictationTranscriber(
                locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
                reportingOptions: streaming ? [.volatileResults, .frequentFinalization] : [],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
        if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        print("\n=== \(mode) ===")
        let resultsTask = Task {
            var index = 0
            var last = ""
            var accumulator = PhraseAssembler()
            do {
                for try await result in transcriber.results {
                    let runs = result.text.runs.compactMap(\.audioTimeRange)
                    let first = runs.first.map { String(format: "%.2f", $0.start.seconds) } ?? "-"
                    let end = runs.last.map { String(format: "%.2f", $0.end.seconds) } ?? "-"
                    print(
                        "#\(index) isFinal=\(result.isFinal) range=\(fmt(result.range)) finalizedThrough=\(String(format: "%.2f", result.resultsFinalizationTime.seconds)) runs=\(first)…\(end) text=\"\(String(result.text.characters))\""
                    )
                    last = String(result.text.characters)
                    accumulator.apply(range: result.range, isFinal: streaming ? result.isFinal : true, text: last, timings: nil)
                    index += 1
                }
            } catch {
                print("results error: \(error)")
            }
            return (last, accumulator.text)
        }

        let context = AnalysisContext()
        if streaming {
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            let analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber], analysisContext: context)
            let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: false)!
            let chunk = Int(0.085 * sampleRate)
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunk, samples.count)
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(end - offset))!
                buffer.frameLength = AVAudioFrameCount(end - offset)
                let channel = buffer.int16ChannelData![0]
                for (i, sample) in samples[offset ..< end].enumerated() {
                    channel[i] = Int16(clamping: Int32((sample * Float(Int16.max)).rounded()))
                }
                continuation.yield(AnalyzerInput(buffer: buffer))
                offset = end
                // Pace roughly like a live mic so frequent finalization has time to fire.
                try await Task.sleep(for: .milliseconds(20))
            }
            continuation.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } else {
            let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: fileURL) }
            try writeCAFFile(samples: samples, to: fileURL)
            let audioFile = try AVAudioFile(forReading: fileURL)
            _ = try await SpeechAnalyzer(
                inputAudioFile: audioFile, modules: [transcriber], analysisContext: context, finishAfterFile: true
            )
        }
        let (last, assembled) = try await resultsTask.value
        print("LAST-ONLY  : \(last)")
        print("ASSEMBLED  : \(assembled)")
        let mentions = { (text: String) in text.lowercased().components(separatedBy: "sentence").count - 1 }
        print("sentence mentions (12 spoken): last-only \(mentions(last)), assembled \(mentions(assembled))")
    }

    // The harness's own adapters, as fixed (the loops above show the raw results and the old last-result-only outcome).
    for (name, run) in await [
        ("runAppleSpeech", runAppleSpeech(samples: samples, language: "en", terms: [])),
        ("runAppleSpeechStreaming", runAppleSpeechStreaming(samples: samples, language: "en", terms: [], chunked: true))
    ] {
        let mentions = run.transcript.lowercased().components(separatedBy: "sentence").count - 1
        print("\n\(name): error=\(run.error ?? "none") sentence mentions=\(mentions)/12 words=\(run.wordConfidences.count)")
        print(run.transcript)
    }
}

private func fmt(_ range: CMTimeRange) -> String {
    String(format: "[%.2f–%.2f]", range.start.seconds, range.end.seconds)
}
