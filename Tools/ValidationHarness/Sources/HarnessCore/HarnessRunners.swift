import Accelerate
import AVFoundation
import FluidAudio
import Foundation
import Speech
import WhisperKit

// MARK: - Result types

public struct WordConfidence: Codable, Sendable {
    public let token: String
    public let confidence: Float

    public init(token: String, confidence: Float) {
        self.token = token
        self.confidence = confidence
    }
}

public struct EngineRun: Codable, Sendable {
    public let engine: String
    public var transcript: String = ""
    /// Only set when a filter (Whisper/Nemotron) actually changed something.
    public var rawTranscriptBeforeFilter: String?
    public var wordConfidences: [WordConfidence] = []
    public var elapsedSeconds: Double = 0
    public var error: String?
    /// Vocabulary-boosted variant, jargon items only.
    public var boostedTranscript: String?
    /// Chunked-streaming variant, marked items only.
    public var chunkedTranscript: String?

    public init(
        engine: String,
        transcript: String = "",
        rawTranscriptBeforeFilter: String? = nil,
        wordConfidences: [WordConfidence] = [],
        elapsedSeconds: Double = 0,
        error: String? = nil,
        boostedTranscript: String? = nil,
        chunkedTranscript: String? = nil
    ) {
        self.engine = engine
        self.transcript = transcript
        self.rawTranscriptBeforeFilter = rawTranscriptBeforeFilter
        self.wordConfidences = wordConfidences
        self.elapsedSeconds = elapsedSeconds
        self.error = error
        self.boostedTranscript = boostedTranscript
        self.chunkedTranscript = chunkedTranscript
    }
}

// MARK: - Per-engine runners (each mirrors its real EchoNode/Core/Transcription/*.swift construction exactly)

public func timed<T>(_ block: () async throws -> T) async rethrows -> (T, Double) {
    let start = Date()
    let value = try await block()
    return (value, Date().timeIntervalSince(start))
}

public func runParakeet(manager: AsrManager, samples: [Float], language: String?) async -> EngineRun {
    var run = EngineRun(engine: "Parakeet")
    do {
        var state = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
        let hint = language.flatMap { Language(rawValue: $0) }
        let (result, elapsed) = try await timed { try await manager.transcribe(samples, decoderState: &state, language: hint) }
        run.transcript = result.text
        run.wordConfidences = (result.tokenTimings ?? []).map { WordConfidence(token: $0.token, confidence: $0.confidence) }
        run.elapsedSeconds = elapsed
    } catch {
        run.error = "\(error)"
    }
    return run
}

public func runWhisper(pipe: WhisperKit, samples: [Float], language: String?, terms: [String]) async -> EngineRun {
    var run = EngineRun(engine: "Whisper")
    do {
        var options = DecodingOptions(language: language, detectLanguage: language == nil)
        options.wordTimestamps = true
        // The shipped WhisperKitTranscriptionEngine does not apply `terms` (see
        // its doc comment), so a Whisper result here with terms is not what the
        // app does. `whisper-prompt-matrix` is the check for whether it could.
        if !terms.isEmpty, let tokenizer = pipe.tokenizer {
            let promptText = terms.joined(separator: ", ")
            options.promptTokens = tokenizer.encode(text: " " + promptText).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let (results, elapsed) = try await timed { try await pipe.transcribe(audioArray: samples, decodeOptions: options) }
        let rawText = results.map(\.text).joined(separator: " ")
        let text = WhisperHallucinationFilter.collapseRepetitionLoops(rawText)
        run.transcript = text
        if text != rawText {
            run.rawTranscriptBeforeFilter = rawText
        }
        run.wordConfidences = results.flatMap(\.segments).compactMap(\.words).flatMap(\.self)
            .map { WordConfidence(token: $0.word, confidence: $0.probability) }
        run.elapsedSeconds = elapsed
    } catch {
        run.error = "\(error)"
    }
    return run
}

func supportedAppleLocale(for language: String?) async -> Locale {
    let requested = language.map { Locale(identifier: $0) } ?? Locale.current
    return await DictationTranscriber.supportedLocale(equivalentTo: requested) ?? requested
}

func wordConfidences(in result: DictationTranscriber.Result) -> [WordConfidence] {
    result.text.runs.map {
        WordConfidence(token: String(result.text[$0.range].characters), confidence: Float($0.transcriptionConfidence ?? 1.0))
    }
}

public func runAppleSpeech(samples: [Float], language: String?, terms: [String], installAssets: Bool = true) async -> EngineRun {
    var run = EngineRun(engine: "Apple Speech")
    do {
        let locale = await supportedAppleLocale(for: language)
        let transcriber = DictationTranscriber(
            locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
            reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        if !installAssets, await AssetInventory.status(forModules: [transcriber]) != .installed {
            throw LatencyModelFiles.Failure.missingAsset("Apple Speech assets for " + locale.identifier)
        }
        if installAssets, let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try writeCAFFile(samples: samples, to: fileURL)
        let audioFile = try AVAudioFile(forReading: fileURL)

        // No volatile reporting requested, so every delivered result is final
        // (`isFinal` itself reads false here: the finalization time stays 0).
        let resultsTask = Task {
            var assembler = PhraseAssembler()
            for try await result in transcriber.results {
                assembler.apply(
                    range: result.range,
                    isFinal: true,
                    text: String(result.text.characters),
                    timings: wordConfidences(in: result)
                )
            }
            return (assembler.text, assembler.tokenTimings ?? [])
        }
        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms]
        }
        let start = Date()
        _ = try await SpeechAnalyzer(inputAudioFile: audioFile, modules: [transcriber], analysisContext: context, finishAfterFile: true)
        let (text, timings) = try await resultsTask.value
        run.transcript = text
        run.wordConfidences = timings
        run.elapsedSeconds = Date().timeIntervalSince(start)
    } catch {
        run.error = "\(error)"
    }
    return run
}

public func runNemotron(manager: UnifiedNemotronHarness, samples: [Float], language: String?, chunked: Bool) async -> EngineRun {
    var run = EngineRun(engine: "Nemotron")
    do {
        let start = Date()
        // Shared app feeder always uses bounded 160 ms chunks.
        let (text, timings) = try await manager.transcribe(samples, language: language)
        run.transcript = text
        run.wordConfidences = timings.map { WordConfidence(token: $0.token, confidence: $0.confidence) }
        run.elapsedSeconds = Date().timeIntervalSince(start)
    } catch {
        run.error = "\(error)"
    }
    return run
}

/// Mirrors `AppleSpeechStreamingTranscriptionEngine.int16Samples(from:)`:
/// scale, clip, then round. `vDSP.floatingPointToInteger` does not saturate
/// on its own, so the clip step is load-bearing for out-of-range input.
func scaledInt16Samples(_ samples: [Float]) -> [Int16] {
    let scaled = vDSP.multiply(Float(Int16.max), samples)
    let clipped = vDSP.clip(scaled, to: Float(Int16.min) ... Float(Int16.max))
    return vDSP.floatingPointToInteger(clipped, integerType: Int16.self, rounding: .towardNearestInteger)
}

public func runAppleSpeechStreaming(
    samples: [Float], language: String?, terms: [String], chunked: Bool, prepare: Bool = false, installAssets: Bool = true
) async -> EngineRun {
    var run = EngineRun(engine: "Apple Speech (Streaming)")
    do {
        let locale = await supportedAppleLocale(for: language)
        let transcriber = DictationTranscriber(
            locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        if !installAssets, await AssetInventory.status(forModules: [transcriber]) != .installed {
            throw LatencyModelFiles.Failure.missingAsset("Apple Speech assets for " + locale.identifier)
        }
        if installAssets, let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms]
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let resultsTask = Task<(String, [WordConfidence]), Error> {
            var assembler = PhraseAssembler()
            for try await result in transcriber.results {
                assembler.apply(
                    range: result.range, isFinal: result.isFinal, text: String(result.text.characters),
                    timings: wordConfidences(in: result)
                )
            }
            return (assembler.text, assembler.tokenTimings ?? [])
        }
        let analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber], analysisContext: context)

        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            throw NSError(domain: "m44", code: 5)
        }
        if prepare {
            try await analyzer.prepareToAnalyze(in: format)
        }
        func feed(_ chunk: ArraySlice<Float>) {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk.count)),
                  let channel = buffer.int16ChannelData?[0]
            else { return }
            buffer.frameLength = AVAudioFrameCount(chunk.count)
            let converted = scaledInt16Samples(Array(chunk))
            converted.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                channel.update(from: base, count: source.count)
            }
            continuation.yield(AnalyzerInput(buffer: buffer))
        }

        let start = Date()
        if chunked {
            let chunkSize = Int(0.085 * sampleRate)
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunkSize, samples.count)
                feed(samples[offset ..< end])
                offset = end
            }
        } else {
            feed(samples[...])
        }
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let (text, timings) = try await resultsTask.value
        run.transcript = text
        run.wordConfidences = timings
        run.elapsedSeconds = Date().timeIntervalSince(start)
    } catch {
        run.error = "\(error)"
    }
    return run
}
