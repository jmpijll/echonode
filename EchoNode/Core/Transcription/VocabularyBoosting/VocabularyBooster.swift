import FluidAudio
import Foundation

/// Post-hoc acoustic vocabulary rescoring for the two FluidAudio-based
/// engines (Parakeet batch, Nemotron streaming) — wraps FluidAudio's CTC
/// keyword-spotting + rescoring pipeline (`CtcKeywordSpotter`,
/// `VocabularyRescorer`), mirroring `FluidAudioCLI`'s own
/// `TranscribeCommand.swift` since `AsrManager` itself exposes no single
/// convenience call for this.
///
/// Deliberately run post-hoc — after a dictation ends, on the complete audio
/// and the final transcript's token timings — rather than live during
/// streaming, matching FluidAudio's own documented recommendation
/// ("consider post-processing the streaming transcript... on the complete
/// audio") and sidestepping their streaming mode's real accuracy
/// limitations entirely. Works identically for Parakeet batch and Nemotron
/// streaming since both ultimately supply the same two inputs: complete raw
/// audio and `[TokenTiming]`. `@MainActor` (not `nonisolated`) to read
/// `VocabularyBoostingModel`'s stored model/spotter directly — matches
/// `ModelManager`'s own MainActor isolation, which already drives every
/// other engine's heavy CoreML inference the same way.
@MainActor
enum VocabularyBooster {
    /// Rescoring is skipped (returns the transcript unchanged) if `terms` is
    /// empty, `tokenTimings` is `nil` (the engine didn't report any), or the
    /// CTC model isn't loaded — every one of these is a "nothing to do"
    /// case, not an error.
    static func rescore(
        transcript: String,
        tokenTimings: [TokenTiming]?,
        audioSamples: [Float],
        terms: [VocabularyBoostTerm],
        model: VocabularyBoostingModel
    ) async -> String {
        guard !terms.isEmpty, let tokenTimings, !tokenTimings.isEmpty,
              model.ctcModels != nil, let spotter = model.spotter,
              // Cached at load time rather than re-parsed from disk per dictation.
              let tokenizer = model.tokenizer
        else {
            return transcript
        }

        do {
            let key = RescorerKey(
                terms: terms, modelGeneration: model.loadGeneration, minSimilarityFloor: Self.minSimilarityFloor
            )
            // Terms, aliases, thresholds and the loaded model are the only
            // inputs to the encoded vocabulary and the rescorer, so repeated
            // dictations with unchanged settings reuse them. The per-recording
            // log probabilities below are never cached.
            let prepared = try await model.rescorerCache.value(for: key) {
                try await Self.buildRescorer(terms: terms, spotter: spotter, tokenizer: tokenizer)
            }
            guard let prepared else { return transcript }

            let spotResult = try await spotter.spotKeywordsWithLogProbs(
                audioSamples: audioSamples, customVocabulary: prepared.vocabulary
            )
            guard !spotResult.logProbs.isEmpty else { return transcript }

            let output = prepared.rescorer.ctcTokenRescore(
                transcript: transcript,
                tokenTimings: tokenTimings,
                logProbs: spotResult.logProbs,
                frameDuration: spotResult.frameDuration,
                cbw: prepared.cbw,
                minSimilarity: prepared.minSimilarity
            )
            return output.text
        } catch {
            // Rescoring is an enhancement, never load-bearing — the same
            // "never fails the dictation" contract AI polish already has.
            // A failed rescoring attempt falls back to the original
            // transcript silently.
            Log.asr.error("Vocabulary rescoring failed, using original transcript: \(error.localizedDescription, privacy: .public)")
            return transcript
        }
    }

    /// Everything about a rescoring that depends only on the vocabulary and
    /// the loaded CTC model.
    struct PreparedRescorer {
        let vocabulary: CustomVocabularyContext
        let rescorer: VocabularyRescorer
        let cbw: Float
        let minSimilarity: Float
    }

    /// What `PreparedRescorer` is a function of. `modelGeneration` changes
    /// whenever `VocabularyBoostingModel` loads a model or drops it.
    struct RescorerKey: Equatable {
        let terms: [VocabularyBoostTerm]
        let modelGeneration: Int
        let minSimilarityFloor: Float
    }

    typealias RescorerCache = LatestValueCache<RescorerKey, PreparedRescorer?>

    private static let minSimilarityFloor: Float = 0.70

    /// `nil` when none of `terms` encodes to any CTC tokens.
    private static func buildRescorer(
        terms: [VocabularyBoostTerm], spotter: CtcKeywordSpotter, tokenizer: CtcTokenizer
    ) async throws -> PreparedRescorer? {
        let vocabularyTerms = terms.compactMap { term -> CustomVocabularyTerm? in
            let tokenIds = tokenizer.encode(term.text)
            guard !tokenIds.isEmpty else { return nil }
            let aliases = term.aliases
            return CustomVocabularyTerm(text: term.text, aliases: aliases.isEmpty ? nil : aliases, ctcTokenIds: tokenIds)
        }
        guard !vocabularyTerms.isEmpty else { return nil }

        // FluidAudio's own vocab-size-based default (`rescorerConfig`) treats
        // EchoNode's usual short (<10-term) vocabulary as "small," applying
        // its loosest similarity floor (0.50) — tuned on FluidAudio's own
        // domain-distinct KWS benchmark, not ordinary dictation where a short
        // vocabulary term can phonetically resemble a common word. At that
        // default, rescoring both recovered real terms *and* replaced
        // unrelated correct words with a vocabulary term ("for inference" →
        // "Parakeet", "model" → "CoreML"). A floor of 0.70 — never *lower*
        // than FluidAudio's size-based default, so a genuinely large
        // vocabulary still gets at least its own stricter tier — eliminated
        // every observed false positive while still recovering the real terms.
        let vocabConfig = ContextBiasingConstants.rescorerConfig(forVocabSize: vocabularyTerms.count)
        let minSimilarity = max(minSimilarityFloor, vocabConfig.minSimilarity)
        let vocabulary = CustomVocabularyContext(terms: vocabularyTerms, minSimilarity: minSimilarity)

        // `ctcModelDirectory` must be `VocabularyBoostingModel.modelDirectory`
        // (where the CTC model and its tokenizer live), not FluidAudio's own
        // default cache directory: `create` does its own
        // `CtcTokenizer.load(from:)` on whatever directory it's given.
        //
        // `spotterRescueEnabled: false` — FluidAudio's own
        // `ContextBiasingConstants.swift` documents its spotter-anchored
        // acoustic rescue pass as "the dominant source of short-keyword
        // over-firing" (#702) and recommends disabling it for this class of
        // vocabulary; together with the `minSimilarity` floor above (neither
        // alone) it eliminated the false positives.
        let rescorer = try await VocabularyRescorer.create(
            spotter: spotter,
            vocabulary: vocabulary,
            config: VocabularyRescorer.Config(spotterRescueEnabled: false),
            ctcModelDirectory: VocabularyBoostingModel.modelDirectory
        )
        return PreparedRescorer(vocabulary: vocabulary, rescorer: rescorer, cbw: vocabConfig.cbw, minSimilarity: minSimilarity)
    }
}
