import AVFoundation
import Foundation
import Speech

/// Engine/session preparation, independently of capture. The process owns
/// one engine; no microphone, captured audio or user state.
func runStreamingStartupLatency(arguments: [String]) async throws {
    guard let engine = arguments.first else {
        throw NSError(domain: "latency", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected apple or nemotron"])
    }
    switch engine {
    case "nemotron":
        let (manager, load) = try await timed { try await loadCachedLatencyNemotron() }
        print("load_seconds=\(load)")
        for index in 0 ..< 6 {
            let (_, seconds) = try await timed {
                await manager.setLanguage("en")
                await manager.reset()
                _ = try await manager.process(samples: [Float](repeating: 0, count: 5600))
            }
            print("setup_\(index == 0 ? "first" : "warm")_seconds=\(seconds)")
        }
    case "apple":
        for index in 0 ..< 6 {
            let start = Date()
            let locale = await supportedAppleLocale(for: "en")
            let transcriber = DictationTranscriber(
                locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: []
            )
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
                throw LatencyModelFiles.Failure.missingAsset("Apple Speech assets for " + locale.identifier)
            }
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            let analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber], analysisContext: AnalysisContext())
            if arguments.contains("--prepare") {
                guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: false)
                else { throw NSError(domain: "latency", code: 3) }
                let negotiation = Date()
                let preferred = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: format)
                print("format_negotiation_seconds=\(Date().timeIntervalSince(negotiation))")
                print(
                    "preferred_rate=\(preferred?.sampleRate ?? 0) preferred_channels=\(preferred?.channelCount ?? 0) preferred_format=\(preferred?.commonFormat.rawValue ?? 0)"
                )
                let preparation = Date()
                try await analyzer.prepareToAnalyze(in: format)
                print("analyzer_prepare_seconds=\(Date().timeIntervalSince(preparation))")
            }
            print("setup_\(index == 0 ? "first" : "warm")_seconds=\(Date().timeIntervalSince(start))")
            continuation.finish()
            await analyzer.cancelAndFinishNow()
        }
    default:
        throw NSError(domain: "latency", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown engine: \(engine)"])
    }
}
