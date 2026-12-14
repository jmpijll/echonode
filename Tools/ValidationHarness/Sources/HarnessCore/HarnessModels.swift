import FluidAudio
import Foundation
import WhisperKit

let appSupportDir = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("EchoNode", isDirectory: true)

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

// MARK: - Model loading (real paths — reuses this machine's already-downloaded models)

public func loadParakeet() async throws -> AsrManager {
    let models: AsrModels
    if ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"] != nil {
        models = try AsrModels.loadLocal(from: whisperModelsRoot.appendingPathComponent(Repo.parakeetV3.folderName), version: .v3)
    } else {
        let placeholder = appSupportDir.appending(path: "Models/parakeet", directoryHint: .notDirectory)
        models = try await AsrModels.downloadAndLoad(to: placeholder, version: .v3) { _ in }
    }
    return AsrManager(config: .default, models: models)
}

/// Parakeet Ultra from FluidAudio's default cache, the same files the app
/// downloads into its own models folder.
public func loadParakeetUltra() async throws -> AsrManager {
    let models: AsrModels
    if ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"] != nil {
        models = try AsrModels.loadLocal(from: whisperModelsRoot.appendingPathComponent(Repo.parakeetUltra.folderName), version: .ultra)
    } else {
        let directory = try await AsrModels.download(to: nil, version: .ultra)
        models = try await AsrModels.load(from: directory, version: .ultra)
    }
    return AsrManager(config: .default, models: models)
}

public func loadWhisper() async throws -> WhisperKit {
    let modelsRoot = whisperModelsRoot
    // Matches WhisperKitTranscriptionEngine.modelVariant exactly (M47-3's
    // quant switch) — stale here until now (M50), harmlessly: M47-3 already
    // verified byte-identical transcripts between the two variants, so no
    // prior WER number is affected, but this was downloading/keeping the
    // superseded ~1.5GB model instead of the ~650MB one the app actually ships.
    let modelFolder: URL = if let cached = WhisperModelFolder
        .existing(variant: "large-v3-v20240930_turbo_632MB", downloadBase: modelsRoot) {
        cached
    } else {
        try await WhisperKit.download(variant: "large-v3-v20240930_turbo_632MB", downloadBase: modelsRoot) { _ in }
    }
    try await prepareHarnessWhisperTokenizer(in: modelsRoot)
    return try await WhisperKit(harnessWhisperConfiguration(modelFolder: modelFolder, modelsRoot: modelsRoot))
}

public func loadNemotron() async throws -> UnifiedNemotronHarness {
    let directory = whisperModelsRoot.appendingPathComponent(Repo.nemotronUnified.folderName)
    let engine = UnifiedNemotronHarness(directory: directory)
    try await engine.prepare()
    return engine
}

public struct CTCVocabModel {
    public let models: CtcModels
    public let spotter: CtcKeywordSpotter
    public let tokenizer: CtcTokenizer
    public let directory: URL
}

/// Loads the app's explicit CTC directory. The historical default-path probe
/// also demonstrates why Unified's streaming configuration needs a fallback:
/// FluidAudio still constructs that rescorer with its unrelated default cache.
public func loadCTCVocabModel() async throws -> (model: CTCVocabModel, realAppPathBugConfirmed: Bool) {
    let modelDirectory = whisperModelsRoot.appendingPathComponent(CtcModelVariant.ctc110m.repo.folderName, isDirectory: true)
    let models = try await CtcModels.downloadAndLoad(to: modelDirectory)
    let spotter = CtcKeywordSpotter(models: models, blankId: models.vocabulary.count)

    var realAppPathBugConfirmed = false
    do {
        _ = try await CtcTokenizer.load(from: CtcModels.defaultCacheDirectory(for: models.variant))
    } catch {
        realAppPathBugConfirmed = true
        print("  Default SDK tokenizer lookup fails; using the explicit app path — \(error)")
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
