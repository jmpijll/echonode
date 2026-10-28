import Accelerate
import AVFoundation
import FluidAudio
import Foundation
import Speech
import WhisperKit

// M44's validation gauntlet. Generates the corpus (Corpus.swift) via `say`,
// runs every item through every applicable engine using each engine's exact
// real construction (copied from EchoNode/Core/Transcription/*.swift, not
// reimplemented from scratch), and writes a structured JSON report plus
// a running progress log to stdout. Reuses this machine's already-downloaded
// models (same paths ModelStorage/each engine's own code computes) so no
// new downloads happen and the real app's models are read, never modified.
//
// Run from this directory: `swift run -c release ValidationHarness <mode>`
// Output: ./m44-report.json (overwritten each run)

let appSupportDir = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("EchoNode", isDirectory: true)
public let sampleRate: Double = 16000

// MARK: - Result types

struct WordConfidence: Codable {
    let token: String
    let confidence: Float
}

struct EngineRun: Codable {
    let engine: String
    var transcript: String = ""
    var rawTranscriptBeforeFilter: String? // only set when a filter (Whisper/Nemotron) actually changed something
    var wordConfidences: [WordConfidence] = []
    var elapsedSeconds: Double = 0
    var error: String?
    var boostedTranscript: String? // vocabulary-boosted variant, jargon items only
    var chunkedTranscript: String? // chunked-streaming variant, marked items only
}

struct ItemReport: Codable {
    let id: String
    let language: String
    let category: String
    let inputText: String
    var runs: [EngineRun] = []
}

// MARK: - Audio

public func synthesize(text: String, voice: String, trailingSilenceSeconds: Double) throws -> [Float] {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("m44_\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: path) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    task.arguments = ["-v", voice, "-o", path.path, "--data-format=LEI16@16000", text]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw NSError(domain: "m44", code: 1, userInfo: [NSLocalizedDescriptionKey: "say failed for voice \(voice)"])
    }
    var samples = try loadSamples(from: path)
    if trailingSilenceSeconds > 0 {
        samples.append(contentsOf: [Float](repeating: 0, count: Int(trailingSilenceSeconds * sampleRate)))
    }
    return samples
}

public func loadSamples(from url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
    else { throw NSError(domain: "m44", code: 2) }
    if file.processingFormat.sampleRate == sampleRate, file.processingFormat.channelCount == 1 {
        try file.read(into: buffer)
    } else {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "m44", code: 3)
        }
        let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: inputBuffer)
        var error: NSError?
        converter.convert(to: buffer, error: &error) { _, status in
            status.pointee = .haveData
            return inputBuffer
        }
        if let error {
            throw error
        }
    }
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
}

/// CAF write for the Apple Speech (batch) file-based path — mirrors
/// AppleSpeechTranscriptionEngine.writeCAFFile exactly.
func writeCAFFile(samples: [Float], to url: URL) throws {
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
          let channel = buffer.floatChannelData?[0]
    else { throw NSError(domain: "m44", code: 4) }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
        guard let base = source.baseAddress else { return }
        channel.update(from: base, count: source.count)
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}

// MARK: - Filters (copied verbatim from EchoNode/Core/Transcription/*Filter.swift)

enum WhisperHallucinationFilter {
    private static let minimumRunLengthToCollapse = 3
    static func collapseRepetitionLoops(_ text: String) -> String {
        let sentences = sentences(in: text)
        guard sentences.count >= minimumRunLengthToCollapse else { return text }
        var result: [String] = []
        var index = 0
        while index < sentences.count {
            let current = sentences[index]
            var runEnd = index + 1
            while runEnd < sentences.count, normalized(sentences[runEnd]) == normalized(current) {
                runEnd += 1
            }
            if runEnd - index >= minimumRunLengthToCollapse {
                result.append(current)
            } else {
                result.append(contentsOf: sentences[index ..< runEnd])
            }
            index = runEnd
        }
        return result.joined()
    }

    private static func normalized(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func sentences(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences]) { substring, _, _, _ in
            if let substring {
                result.append(substring)
            }
        }
        return result
    }
}

enum NemotronArtifactFilter {
    private static let bracketedTokenPattern = "<[^<>\\s]+>"
    static func stripLeakedTokens(_ text: String) -> String {
        guard text.contains("<") else { return text }
        let stripped = text.replacingOccurrences(of: bracketedTokenPattern, with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Model loading (real paths — reuses this machine's already-downloaded models)

public func loadParakeet() async throws -> AsrManager {
    let placeholder = appSupportDir.appending(path: "Models/parakeet", directoryHint: .notDirectory)
    let models = try await AsrModels.downloadAndLoad(to: placeholder, version: .v3) { _ in }
    return AsrManager(config: .default, models: models)
}

/// Parakeet Ultra from FluidAudio's default cache, the same files the app
/// downloads into its own models folder.
public func loadParakeetUltra() async throws -> AsrManager {
    let directory = try await AsrModels.download(to: nil, version: .ultra)
    let models = try await AsrModels.load(from: directory, version: .ultra)
    return AsrManager(config: .default, models: models)
}

public func loadWhisper() async throws -> WhisperKit {
    let modelsRoot = whisperModelsRoot
    // Matches WhisperKitTranscriptionEngine.modelVariant exactly (M47-3's
    // quant switch) — stale here until now (M50), harmlessly: M47-3 already
    // verified byte-identical transcripts between the two variants, so no
    // prior WER number is affected, but this was downloading/keeping the
    // superseded ~1.5GB model instead of the ~650MB one the app actually ships.
    let modelFolder = try await WhisperKit.download(variant: "large-v3-v20240930_turbo_632MB", downloadBase: modelsRoot) { _ in }
    try await prepareHarnessWhisperTokenizer(in: modelsRoot)
    return try await WhisperKit(harnessWhisperConfiguration(modelFolder: modelFolder, modelsRoot: modelsRoot))
}

func loadNemotron() async throws -> StreamingNemotronMultilingualAsrManager {
    let modelsRoot = appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
    let shared = try await StreamingNemotronMultilingualAsrManager.downloadAndPreloadShared(
        languageCode: "auto", chunkMs: 1120, to: modelsRoot
    ) { _ in }
    let manager = StreamingNemotronMultilingualAsrManager()
    try await manager.loadFromShared(shared)
    return manager
}

public struct CTCVocabModel {
    public let models: CtcModels
    public let spotter: CtcKeywordSpotter
    public let tokenizer: CtcTokenizer
    public let directory: URL
}

/// M44 finding, confirmed here: `VocabularyBoostingModel.swift`'s real
/// `runPrepare()` downloads CTC models to EchoNode's own managed directory
/// (`Self.modelDirectory` — matches `modelDirectory` below) but then loads
/// the tokenizer from `CtcModels.defaultCacheDirectory(for:)`, a completely
/// different, FluidAudio-owned default cache location that `downloadAndLoad
/// (to:)` never populates — confirmed by reading FluidAudio's own vendored
/// source (`CtcModels.swift`/`CtcTokenizer.swift`): the two paths are
/// unconditionally different (`.../EchoNode/Models/...` vs
/// `.../FluidAudio/Models/...`), so `CtcTokenizer.load` throws
/// `tokenizerNotFound` on any machine that hasn't *also* independently
/// populated FluidAudio's own default cache (e.g. via an unrelated raw
/// FluidAudio CLI download) — reproduced live on this machine. The real
/// app's own `do/catch` swallows this into a misleading "Download failed —
/// check your internet connection" status, when the actual model download
/// succeeded correctly and only the tokenizer *lookup path* is wrong.
/// This function loads the tokenizer from the *correct* directory so the
/// rest of the gauntlet can exercise real CTC rescoring — see the M44
/// report for the standalone repro of the real (buggy) path.
public func loadCTCVocabModel() async throws -> (model: CTCVocabModel, realAppPathBugConfirmed: Bool) {
    let modelDirectory = appSupportDir
        .appending(path: "Models", directoryHint: .isDirectory)
        .appendingPathComponent(CtcModelVariant.ctc110m.repo.folderName, isDirectory: true)
    let models = try await CtcModels.downloadAndLoad(to: modelDirectory)
    let spotter = CtcKeywordSpotter(models: models, blankId: models.vocabulary.count)

    var realAppPathBugConfirmed = false
    do {
        _ = try await CtcTokenizer.load(from: CtcModels.defaultCacheDirectory(for: models.variant))
    } catch {
        realAppPathBugConfirmed = true
        print("  CONFIRMED BUG: real app's tokenizer-loading path fails — \(error)")
    }

    let tokenizer = try await CtcTokenizer.load(from: modelDirectory)
    return (CTCVocabModel(models: models, spotter: spotter, tokenizer: tokenizer, directory: modelDirectory), realAppPathBugConfirmed)
}

// MARK: - Vocabulary boosting (copied from VocabularyBooster.rescore)

/// Mirrors `VocabularyBooster.rescore` exactly, including its M44 fixes:
/// the correct CTC model directory (both bugs), `minSimilarity` raised to
/// `max(0.70, vocabConfig.minSimilarity)`, and `spotterRescueEnabled: false`
/// — see that function's own doc comments for why. Keeping this in sync
/// with the real app means a future harness run validates the actual
/// shipped behavior, not a stale pre-fix baseline.
public func rescoreWithVocabulary(
    transcript: String, tokenTimings: [TokenTiming]?, audioSamples: [Float], terms: [String], ctc: CTCVocabModel,
    ctcModelDirectory: URL, debug: Bool = false
) async -> String? {
    guard let tokenTimings, !tokenTimings.isEmpty else {
        if debug {
            print("    [rescore debug] no tokenTimings")
        }
        return nil
    }
    do {
        let vocabularyTerms = terms.compactMap { term -> CustomVocabularyTerm? in
            let tokenIds = ctc.tokenizer.encode(term)
            guard !tokenIds.isEmpty else { return nil }
            return CustomVocabularyTerm(text: term, aliases: nil, ctcTokenIds: tokenIds)
        }
        guard !vocabularyTerms.isEmpty else {
            if debug {
                print("    [rescore debug] vocabularyTerms empty after tokenizer.encode")
            }
            return nil
        }
        let vocabConfig = ContextBiasingConstants.rescorerConfig(forVocabSize: vocabularyTerms.count)
        let minSimilarity = max(0.70, vocabConfig.minSimilarity)
        let vocabulary = CustomVocabularyContext(terms: vocabularyTerms, minSimilarity: minSimilarity)
        let spotResult = try await ctc.spotter.spotKeywordsWithLogProbs(audioSamples: audioSamples, customVocabulary: vocabulary)
        if debug {
            print("    [rescore debug] logProbs count: \(spotResult.logProbs.count)")
        }
        guard !spotResult.logProbs.isEmpty else { return nil }
        let rescorer = try await VocabularyRescorer.create(
            spotter: ctc.spotter, vocabulary: vocabulary, config: VocabularyRescorer.Config(spotterRescueEnabled: false),
            ctcModelDirectory: ctcModelDirectory
        )
        let output = rescorer.ctcTokenRescore(
            transcript: transcript, tokenTimings: tokenTimings, logProbs: spotResult.logProbs,
            frameDuration: spotResult.frameDuration, cbw: vocabConfig.cbw, minSimilarity: minSimilarity
        )
        return output.text
    } catch {
        if debug {
            print("    [rescore debug] error: \(error)")
        }
        return nil
    }
}

// MARK: - Per-engine runners (each mirrors its real EchoNode/Core/Transcription/*.swift construction exactly)

public func timed<T>(_ block: () async throws -> T) async rethrows -> (T, Double) {
    let start = Date()
    let value = try await block()
    return (value, Date().timeIntervalSince(start))
}

func runParakeet(manager: AsrManager, samples: [Float], language: String?) async -> EngineRun {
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

func runWhisper(pipe: WhisperKit, samples: [Float], language: String?, terms: [String]) async -> EngineRun {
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

func runAppleSpeech(samples: [Float], language: String?, terms: [String], installAssets: Bool = true) async -> EngineRun {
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

func runNemotron(manager: StreamingNemotronMultilingualAsrManager, samples: [Float], language: String?, chunked: Bool) async -> EngineRun {
    var run = EngineRun(engine: "Nemotron")
    do {
        let start = Date()
        await manager.setLanguage(language)
        await manager.reset()
        let silenceCount = Int(0.35 * sampleRate)
        _ = try await manager.process(samples: [Float](repeating: 0, count: silenceCount))
        if chunked {
            let chunkSize = Int(0.085 * sampleRate)
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunkSize, samples.count)
                _ = try await manager.process(samples: Array(samples[offset ..< end]))
                offset = end
            }
        } else {
            _ = try await manager.process(samples: samples)
        }
        let (rawText, timings) = try await manager.finishWithTokenTimings()
        let text = NemotronArtifactFilter.stripLeakedTokens(rawText)
        run.transcript = text
        if text != rawText {
            run.rawTranscriptBeforeFilter = rawText
        }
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

func runAppleSpeechStreaming(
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

// MARK: - Orchestration

public func runValidationHarness() async throws {
    // Line-buffer stdout even when redirected to a log file, so long
    // background runs show live progress instead of block-buffered
    // silence (observed: an hour-long bench with an empty log).
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = Array(CommandLine.arguments.dropFirst())
    switch args.first {
    case "m44":
        try await runM44Gauntlet()
    case "apple-phrases":
        try await runApplePhrasesProbe()
    case "fetch-fleurs":
        try await Fleurs.fetch(languages: ["en", "nl", "de", "fr", "es"])
        print("FLEURS fetch complete.")
    case "voicelock":
        try await runVoiceLockSpike()
    case "voicelock-fleurs":
        var samplePerLanguage = 20
        if let index = args.firstIndex(of: "--sample"), index + 1 < args.count, let value = Int(args[index + 1]) {
            samplePerLanguage = value
        }
        try await runVoiceLockFleursSpike(samplePerLanguage: samplePerLanguage)
    case "voicelock-silence":
        var samplePerLanguage = 15
        if let index = args.firstIndex(of: "--sample"), index + 1 < args.count, let value = Int(args[index + 1]) {
            samplePerLanguage = value
        }
        try await runVoiceLockSilenceSpike(samplePerLanguage: samplePerLanguage)
    case "ensemble", "ambient-vocab":
        print(
            "`\(args[0])` moved with the other parked research to the separate executable — "
                + "run `swift run -c release ValidationHarnessResearch \(args[0])`."
        )
        exit(64)
    case "whisper-tokenizer":
        try await prepareHarnessWhisperTokenizer(in: whisperModelsRoot)
    case "whisper-offline":
        try await runWhisperOfflineCheck(cpuOnly: args.contains("--cpu-only"))
    case "whisper-prompt-matrix":
        try await runWhisperPromptMatrix(wordTimestamps: args.contains("--word-timestamps"))
    case "whisper-prompt-debug":
        // Standalone repro for a real bug found while building the M52
        // ambient-vocab spike above: `WhisperKitTranscriptionEngine.
        // transcribe()`'s `options.promptTokens` (M22's Whisper
        // vocabulary-boosting mechanism) makes `pipe.transcribe` return
        // an EMPTY transcript — no thrown error, `noSpeechProb` still
        // 0.0 — for every non-empty term list tried, including the
        // app's own `sharedVocabularyTerms` reproduced here byte-for-
        // byte. `wordTimestamps` is not the cause (tried both). Confirms
        // this is a standing bug in shipped M22 functionality, not
        // something new the M52 corpus introduced — silently drops the
        // whole dictation for anyone using Whisper + saved vocabulary
        // terms together (`DictationCoordinator.swift`'s insertion gate
        // skips on an empty transcript). Left in as a fast repro for
        // whoever picks up the fix.
        let pipe = try await loadWhisper()
        print("Whisper loaded")
        let samples = try synthesize(
            text: "I'm testing whether EchoNode's FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.",
            voice: "Samantha", trailingSilenceSeconds: 0.3
        )
        for terms in [[], sharedVocabularyTerms] {
            var options = DecodingOptions(language: "en", detectLanguage: false)
            if !terms.isEmpty, let tokenizer = pipe.tokenizer {
                let promptText = terms.joined(separator: ", ")
                let encoded = tokenizer.encode(text: " " + promptText)
                let filtered = encoded.filter { $0 < tokenizer.specialTokens.specialTokenBegin }
                print("  promptText='\(promptText)' filtered=\(filtered)")
                options.promptTokens = filtered
            }
            let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
            for (i, r) in results.enumerated() {
                print("  segment[\(i)] text='\(r.text)' noSpeechProb=\(r.segments.map(\.noSpeechProb))")
            }
        }
    case "bench":
        var options = BenchOptions()
        if args.contains("--smoke") {
            options.smoke = true
        }
        if args.contains("--write-baseline") {
            options.writeBaseline = true
        }
        if args.contains("--no-fleurs") {
            options.includeFleurs = false
        }
        if args.contains("--no-sensevoice") {
            options.includeSenseVoice = false
        }
        if args.contains("--exhaustive-fleurs") {
            options.fleursSamplePerLanguage = nil
        }
        if let index = args.firstIndex(of: "--fleurs-sample"), index + 1 < args.count {
            options.fleursSamplePerLanguage = Int(args[index + 1])
        }
        try await runBench(options: options)
    case "cohere-native":
        // Verification spike for FluidAudio's own first-party Cohere
        // Transcribe pipeline (v0.15.5 — the exact version this app
        // ships), discovered while investigating the M47 Cohere-adapter
        // follow-up. Downloads FluidInference/cohere-transcribe-03-2026-
        // coreml/q8 (pre-compiled, first-party — NOT the third-party
        // conversion the earlier from-scratch spike used) and runs it
        // against real audio via CoherePipeline.transcribeLong.
        let baseDir = appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
        print("Downloading FluidInference/cohere-transcribe-03-2026-coreml/q8 (this may take a while for the ~1GB encoder)...")
        try await ModelHub.download(.cohereTranscribeCoreml, to: baseDir) { progress in
            // Deliberately no per-callback print here — progress resets
            // per-file, so logging every callback floods the log with
            // "0%" at the start of each new file. A start/whole-download
            // completion message is enough for this diagnostic.
            _ = progress
        }
        print("Download complete.")
        let modelsDir = baseDir.appendingPathComponent(Repo.cohereTranscribeCoreml.folderName)
        print("Loading models from \(modelsDir.path)...")
        // .cpuAndGPU, not .cpuAndNeuralEngine: ANE compilation of this
        // model needs several GB of scratch space under
        // ~/Library/Caches/.../com.apple.e5rt.e5bundlecache (hit a real
        // disk-full here with 7GB free) — the same class of ANE
        // cold-compile cost the third-party conversion's own benchmark
        // JSON documented. Revisit ANE vs GPU as a real compute-unit
        // decision once transcript quality itself is verified.
        let cohereModels = try await CoherePipeline.loadModels(
            encoderDir: modelsDir, decoderDir: modelsDir, vocabDir: modelsDir, computeUnits: .cpuAndGPU
        )
        print("Loaded. decoderVariant=\(cohereModels.decoderVariant)")
        let cpipeline = CoherePipeline()

        let testSet: [(String, String, CohereAsrConfig.Language)] = [
            ("The quick brown fox jumps over the lazy dog near the riverbank this morning.", "Samantha", .english),
            ("Dit is een echte test van de nieuwe spraakherkenning in het Nederlands.", "Xander", .dutch),
            ("Dies ist ein kurzer deutscher Testsatz für automatische Spracherkennung.", "Anna", .german)
        ]
        for (text, voice, language) in testSet {
            let samples = try synthesize(text: text, voice: voice, trailingSilenceSeconds: 0)
            let start = Date()
            let result = try await cpipeline.transcribe(audio: samples, models: cohereModels, language: language)
            print("[\(language)] (\(Date().timeIntervalSince(start))s): \(result.text)")
        }

        // Long-form: exercise transcribeLong's >35s chunking + merge path
        // for real (the earlier en-multi-1 test was only ~13s — pass-
        // through, never touching the chunk/merge code at all). Reuse
        // the M46 harness's cached ~60s long-form clips.
        for (id, voice, language) in [("lf-en-1", "Samantha", CohereAsrConfig.Language.english), ("lf-nl-1", "Xander", .dutch)] {
            let path = FileManager.default.currentDirectoryPath + "/.corpus/synth/\(id.replacingOccurrences(of: "-", with: "_"))__\(voice).wav"
            guard FileManager.default.fileExists(atPath: path) else {
                print("\n(\(id) not cached — run the main bench corpus first to generate it)")
                continue
            }
            let longSamples = try loadSamples(from: URL(fileURLWithPath: path))
            print(
                "\nLong-form chunking test: \(id), \(Double(longSamples.count) / sampleRate)s audio (>35s exercises real chunk+merge)"
            )
            let start = Date()
            let longResult = try await cpipeline.transcribeLong(audio: longSamples, models: cohereModels, language: language)
            print("transcribeLong (\(Date().timeIntervalSince(start))s): \(longResult.text)")
        }

        // Real accuracy check for this specific q8 FluidAudio-hosted
        // variant (distinct precision from the earlier 4-bit third-party
        // adapter) — 10 real FLEURS clips per language.
        let manifestPath = FileManager.default.currentDirectoryPath + "/bench-manifest.json"
        if FileManager.default.fileExists(atPath: manifestPath) {
            struct MItem: Decodable { let id: String
                let audio: String
                let language: String
                let source: String
                let reference: String
            }
            let items = try JSONDecoder().decode([MItem].self, from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
            var byLang: [String: [MItem]] = [:]
            for item in items where item.source == "fleurs" {
                byLang[item.language, default: []].append(item)
            }
            let langMap: [String: CohereAsrConfig.Language] = [
                "en": .english,
                "nl": .dutch,
                "de": .german,
                "fr": .french,
                "es": .spanish
            ]
            print("\n=== Cohere (FluidAudio q8) — FLEURS WER ===")
            for (code, cLang) in langMap.sorted(by: { $0.key < $1.key }) {
                guard let clips = byLang[code]?.prefix(10) else { continue }
                var totalWER = 0.0
                var count = 0
                for clip in clips {
                    let samples = try loadSamples(from: URL(fileURLWithPath: clip.audio))
                    let result = try await cpipeline.transcribe(audio: samples, models: cohereModels, language: cLang)
                    totalWER += WER.compute(reference: clip.reference, hypothesis: result.text)
                    count += 1
                }
                print("\(code): \(String(format: "%.1f%%", totalWER / Double(count) * 100)) (n=\(count))")
            }
        }
    case "whisper-variant":
        // M47 candidate column: run the full manifest through an
        // arbitrary WhisperKit model variant (e.g. "large-v3" to answer
        // "is the shipped turbo costing accuracy?"). Same record shape;
        // report lands in whisper-<variant>-report.json.
        guard args.count >= 2 else {
            print("Usage: ValidationHarness whisper-variant <variant>")
            exit(1)
        }
        let variant = args[1]
        let manifest2URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        struct MItem2: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String?
            let reference: String
        }
        let items2 = try JSONDecoder().decode([MItem2].self, from: Data(contentsOf: manifest2URL))
        print("Whisper variant column [\(variant)] — \(items2.count) items")
        let modelsRoot = appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
        let folder = try await WhisperKit.download(variant: variant, downloadBase: modelsRoot) { _ in }
        try await prepareHarnessWhisperTokenizer(in: modelsRoot)
        let pipe = try await WhisperKit(harnessWhisperConfiguration(modelFolder: folder, modelsRoot: modelsRoot))
        print("Model ready.")
        var variantRecords: [BenchRecord] = []
        for (index, item) in items2.enumerated() {
            if index % 25 == 0 {
                print("[\(index + 1)/\(items2.count)] \(item.id)")
            }
            let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
            let run = await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: [])
            variantRecords.append(BenchRecord(
                engine: "Whisper-\(variant)*", id: item.id, language: item.language, profile: item.profile,
                source: item.source, category: item.category ?? "unknown",
                wer: run.error == nil ? WER.compute(reference: item.reference, hypothesis: run.transcript) : 1.0,
                elapsedSeconds: run.elapsedSeconds, transcript: run.transcript, error: run.error
            ))
        }
        var variantSums: [String: (Double, Int)] = [:]
        for r in variantRecords where r.error == nil {
            let key = "\(r.engine)|\(r.language)|\(r.profile)"
            let entry = variantSums[key] ?? (0, 0)
            variantSums[key] = (entry.0 + r.wer, entry.1 + 1)
        }
        print("\n| Engine | Language | Profile | Mean WER |\n| --- | --- | --- | --- |")
        for (key, value) in variantSums.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|")
            print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) |")
        }
        printCategoryTable(variantRecords)
        let variantEncoder = JSONEncoder()
        variantEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try variantEncoder.encode(variantRecords).write(
            to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("whisper-\(variant)-report.json")
        )
        print("Report written to whisper-\(variant)-report.json")
    case "sensevoice":
        // Standalone retry for the SenseVoice column (its model download
        // stalled behind HF rate-limiting during the first full bench).
        // English items only — the model is zh/en/ja/ko/yue.
        let manifestURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        struct MItem: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String?
            let reference: String
        }
        let items = try JSONDecoder().decode([MItem].self, from: Data(contentsOf: manifestURL))
            .filter { $0.language == "en" }
        print("SenseVoice column — \(items.count) English items")
        let sense = try await loadSenseVoice()
        print("Model ready.")
        var records: [BenchRecord] = []
        for (index, item) in items.enumerated() {
            if index % 25 == 0 {
                print("[\(index + 1)/\(items.count)] \(item.id)")
            }
            let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
            let (text, elapsed, error) = await runSenseVoice(manager: sense, samples: samples)
            records.append(BenchRecord(
                engine: "SenseVoice*", id: item.id, language: item.language, profile: item.profile,
                source: item.source, category: item.category ?? "unknown",
                wer: error == nil ? WER.compute(reference: item.reference, hypothesis: text) : 1.0,
                elapsedSeconds: elapsed, transcript: text, error: error
            ))
        }
        var sums: [String: (Double, Int)] = [:]
        for r in records where r.error == nil {
            let key = "\(r.engine)|\(r.language)|\(r.profile)"
            let entry = sums[key] ?? (0, 0)
            sums[key] = (entry.0 + r.wer, entry.1 + 1)
        }
        print("\n| Engine | Language | Profile | Mean WER |\n| --- | --- | --- | --- |")
        for (key, value) in sums.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|")
            print("| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(String(format: "%.1f%%", value.0 / Double(value.1) * 100)) |")
        }
        printCategoryTable(records)
        let senseEncoder = JSONEncoder()
        senseEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try senseEncoder.encode(records).write(
            to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("sensevoice-report.json")
        )
        print("Report written to sensevoice-report.json")
    case "export-manifest":
        // Writes the bench task list (absolute audio paths + references)
        // for external candidate-model columns (Tools/Qwen3Bench) to
        // consume — same items, same references, so WER merges honestly.
        var options = BenchOptions()
        if let index = args.firstIndex(of: "--fleurs-sample"), index + 1 < args.count {
            options.fleursSamplePerLanguage = Int(args[index + 1])
        }
        let tasks = try buildBenchTasks(options: options)
        struct ManifestItem: Codable {
            let id: String
            let audio: String
            let language: String
            let profile: String
            let source: String
            let category: String
            let reference: String
        }
        let items = tasks.map {
            ManifestItem(
                id: $0.id, audio: $0.audioURL.path, language: $0.language,
                profile: $0.profile, source: $0.source, category: $0.category, reference: $0.reference
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("bench-manifest.json")
        try encoder.encode(items).write(to: url)
        print("Manifest written: \(items.count) items → bench-manifest.json")
    case "parakeet-audition":
        try await ParakeetAudition.run(arguments: Array(args.dropFirst()))
    case "parakeet-audition-report":
        try ParakeetAudition.report(arguments: Array(args.dropFirst()))
    case "longform":
        try await LongForm.run(arguments: Array(args.dropFirst()))
    case "longform-report":
        try LongForm.report(arguments: Array(args.dropFirst()))
    case "streaming-startup-latency":
        try await runStreamingStartupLatency(arguments: Array(args.dropFirst()))
    case "latency":
        try await runLatency(arguments: Array(args.dropFirst()))
    case "regression":
        var options = BenchOptions()
        options.regressionOnly = true
        options.includeFleurs = false
        options.includeMultiVoice = false
        options.includeDegraded = false
        options.includeSenseVoice = false
        try await runBench(options: options)
    default:
        print("""
        ValidationHarness — EchoNode's engine gauntlet (M44) + WER benchmark (M46)

        Usage: swift run -c release ValidationHarness <mode>
          m44                    Legacy M44 gauntlet (transcript collection, vocabulary/chunked probes)
          fetch-fleurs           Download the FLEURS real-speech corpus (5 languages, ~1.2GB, one-time)
          bench                  Full WER benchmark: engines × languages × profiles
            --smoke              Tiny subset (2 clean items/language, no extras) to validate the pipeline
            --write-baseline     Persist this run's aggregates as baseline.json
            --fleurs-sample N    FLEURS clips per language (default 60)
            --exhaustive-fleurs  Use every downloaded FLEURS clip
            --no-fleurs / --no-sensevoice
          latency <engine> <audio>  One engine per process; one first and five warm inferences
          streaming-startup-latency <apple|nemotron>  Session setup without a microphone
          regression             Pre-tag gate: clean subset vs baseline.json; exits 2 on missing baseline,
                                 missing cells, skipped/errored items, or any WER regression
          parakeet-audition <v3|ultra>   Candidate audition: WER, latency and memory for one Parakeet
                                         version over synthetic + all FLEURS clips (one process per version)
            --tag NAME / --fleurs-sample N
          parakeet-audition-report A B   Paired comparison (95% bootstrap CI) of two audition reports (--strip-unk re-scores B without <unk>)
          longform <v3|ultra>    Long-dictation check: 1–3 minute recordings joined from FLEURS clips, through the
                                 app's long-form path (one process per version)
            --tag NAME / --per-language N
          longform-report A B    Long-form WER with paired 95% CIs, window damage, <unk>, latency, memory (--strip-unk as above)
          voicelock              M51 spike: enroll a voice, measure false-accept/false-reject vs the multi-voice matrix
          voicelock-fleurs       M51 follow-up: same question against real FLEURS speech (split-half genuine, cross-clip impostor)
            --sample N           FLEURS clips per language (default 20)
          voicelock-silence      M60 spike: pad FLEURS clips with leading/trailing silence, measure embedding distortion
            --sample N           FLEURS clips per language (default 15)
          whisper-prompt-debug   Repro for the M52-found Whisper promptTokens bug (empty transcript whenever terms is non-empty)
          whisper-prompt-matrix  Whisper vocabulary-prompt shapes × audio: flags empty and corrupted transcripts (M59 check)
            --word-timestamps    decode with word timestamps on, as confidence highlighting does
          whisper-tokenizer      Fetches only the tokenizer into Models, never model weights
          whisper-offline        Loads the downloaded Whisper model from disk without WhisperKit.download and transcribes
                                 (run under `sandbox-exec -p '(version 1)(allow default)(deny network*)'` to prove it offline)

          Parked research (M50 ensemble, M52 ambient-vocab) lives in the separate
          research executable: swift run -c release ValidationHarnessResearch <mode>
        """)
    }
}

func runM44Gauntlet() async throws {
    print("M44 validation gauntlet — \(corpus.count) corpus items")
    print("Loading models (reusing this machine's already-downloaded weights)...")

    async let parakeetTask = loadParakeet()
    async let whisperTask = loadWhisper()
    async let nemotronTask = loadNemotron()
    async let ctcTask = loadCTCVocabModel()

    let parakeet = try await parakeetTask
    print("  Parakeet loaded")
    let nemotron = try await nemotronTask
    print("  Nemotron loaded")
    let (ctc, ctcRealPathBugConfirmed) = try await ctcTask
    print("  CTC vocabulary model loaded (real-app tokenizer path bug confirmed: \(ctcRealPathBugConfirmed))")

    // WhisperKit's own ArgmaxCore cache-validation layer intermittently
    // throws `invalidMetadataError` trying to remove a stale
    // `*.metadata` sidecar under its own `.cache/huggingface/download`
    // tree — a different file each time, unrelated to this harness's
    // own code (confirmed: real model files and permissions are fine).
    // Retried a few times, but kept fully optional either way — a flaky
    // third-party cache shouldn't block validating the other 4 engines.
    var whisper: WhisperKit?
    var whisperAttempts = 0
    while whisper == nil, whisperAttempts < 3 {
        whisperAttempts += 1
        whisper = try? await (whisperAttempts == 1 ? whisperTask : loadWhisper())
        if whisper == nil {
            print("  Whisper load failed (attempt \(whisperAttempts)), retrying...")
        }
    }
    if whisper != nil {
        print("  Whisper loaded")
    } else {
        print("  Whisper unavailable after \(whisperAttempts) attempts — skipping it for this run")
    }

    var reports: [ItemReport] = []
    for (index, item) in corpus.enumerated() {
        print("[\(index + 1)/\(corpus.count)] \(item.id) (\(item.language)/\(item.category.rawValue))")
        var report = ItemReport(id: item.id, language: item.language, category: item.category.rawValue, inputText: item.text)
        do {
            let samples = try synthesize(text: item.text, voice: item.voice, trailingSilenceSeconds: item.trailingSilenceSeconds)

            var parakeetRun = await runParakeet(manager: parakeet, samples: samples, language: item.language)
            var whisperRun: EngineRun = if let pipe = whisper {
                await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: [])
            } else {
                EngineRun(engine: "Whisper", error: "unavailable this run (see harness log)")
            }
            var appleRun = await runAppleSpeech(samples: samples, language: item.language, terms: [])
            var nemotronRun = await runNemotron(manager: nemotron, samples: samples, language: item.language, chunked: false)
            var appleStreamRun = await runAppleSpeechStreaming(samples: samples, language: item.language, terms: [], chunked: false)

            if let terms = item.vocabularyTerms {
                if let pipe = whisper {
                    let whisperBoosted = await runWhisper(pipe: pipe, samples: samples, language: item.language, terms: terms)
                    whisperRun.boostedTranscript = whisperBoosted.transcript
                }
                let appleBoosted = await runAppleSpeech(samples: samples, language: item.language, terms: terms)
                appleRun.boostedTranscript = appleBoosted.transcript
                let appleStreamBoosted = await runAppleSpeechStreaming(
                    samples: samples,
                    language: item.language,
                    terms: terms,
                    chunked: false
                )
                appleStreamRun.boostedTranscript = appleStreamBoosted.transcript

                let parakeetTimings = try? await { () -> [TokenTiming] in
                    var state = try await TdtDecoderState(decoderLayers: parakeet.decoderLayerCount)
                    let hint = Language(rawValue: item.language)
                    return try await parakeet.transcribe(samples, decoderState: &state, language: hint).tokenTimings ?? []
                }()
                if let parakeetTimings {
                    parakeetRun.boostedTranscript = await rescoreWithVocabulary(
                        transcript: parakeetRun.transcript, tokenTimings: parakeetTimings, audioSamples: samples, terms: terms,
                        ctc: ctc, ctcModelDirectory: ctc.directory
                    )
                }
                let (nemotronRaw, nemotronTimings) = await (try? { () -> (String, [TokenTiming]) in
                    await nemotron.setLanguage(item.language)
                    await nemotron.reset()
                    let silenceCount = Int(0.35 * sampleRate)
                    _ = try await nemotron.process(samples: [Float](repeating: 0, count: silenceCount))
                    _ = try await nemotron.process(samples: samples)
                    return try await nemotron.finishWithTokenTimings()
                }()) ?? (nil, nil)
                if let nemotronRaw, let nemotronTimings {
                    nemotronRun.boostedTranscript = await rescoreWithVocabulary(
                        transcript: NemotronArtifactFilter.stripLeakedTokens(nemotronRaw), tokenTimings: nemotronTimings,
                        audioSamples: samples, terms: terms, ctc: ctc, ctcModelDirectory: ctc.directory
                    )
                }
            }

            if item.testChunkedStreaming {
                let nemotronChunked = await runNemotron(manager: nemotron, samples: samples, language: item.language, chunked: true)
                nemotronRun.chunkedTranscript = nemotronChunked.transcript
                let appleStreamChunked = await runAppleSpeechStreaming(
                    samples: samples,
                    language: item.language,
                    terms: [],
                    chunked: true
                )
                appleStreamRun.chunkedTranscript = appleStreamChunked.transcript
            }

            report.runs = [parakeetRun, whisperRun, appleRun, nemotronRun, appleStreamRun]
        } catch {
            report.runs = [EngineRun(engine: "ALL", error: "\(error)")]
        }
        reports.append(report)
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(reports)
    let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("m44-report.json")
    try data.write(to: outputURL)
    print("\nDone. Report written to \(outputURL.path)")
}
