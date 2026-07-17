import FluidAudio
import Foundation

/// Post-hoc acoustic vocabulary rescoring (M22) for the two FluidAudio-based
/// engines (Parakeet batch, Nemotron streaming) — wraps FluidAudio's CTC
/// keyword-spotting + rescoring pipeline (`CtcKeywordSpotter`,
/// `VocabularyRescorer`), reverse-engineered from `FluidAudioCLI`'s own
/// `TranscribeCommand.swift` since `AsrManager` itself exposes no single
/// convenience call for this (see `docs/RESEARCH.md`'s M22 entries).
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
              let ctcModels = model.ctcModels, let spotter = model.spotter,
              // Cached at load time (M25 review fix) — previously re-read and
              // re-parsed tokenizer.json from disk on every boosted dictation.
              let tokenizer = model.tokenizer
        else {
            return transcript
        }

        do {
            let vocabularyTerms = terms.compactMap { term -> CustomVocabularyTerm? in
                let tokenIds = tokenizer.encode(term.text)
                guard !tokenIds.isEmpty else { return nil }
                let aliases = term.aliases
                return CustomVocabularyTerm(text: term.text, aliases: aliases.isEmpty ? nil : aliases, ctcTokenIds: tokenIds)
            }
            guard !vocabularyTerms.isEmpty else { return transcript }

            let vocabConfig = ContextBiasingConstants.rescorerConfig(forVocabSize: vocabularyTerms.count)
            let vocabulary = CustomVocabularyContext(
                terms: vocabularyTerms, minSimilarity: vocabConfig.minSimilarity
            )

            let spotResult = try await spotter.spotKeywordsWithLogProbs(
                audioSamples: audioSamples, customVocabulary: vocabulary
            )
            guard !spotResult.logProbs.isEmpty else { return transcript }

            let rescorer = try await VocabularyRescorer.create(
                spotter: spotter,
                vocabulary: vocabulary,
                ctcModelDirectory: CtcModels.defaultCacheDirectory(for: ctcModels.variant)
            )
            let output = rescorer.ctcTokenRescore(
                transcript: transcript,
                tokenTimings: tokenTimings,
                logProbs: spotResult.logProbs,
                frameDuration: spotResult.frameDuration,
                cbw: vocabConfig.cbw,
                minSimilarity: vocabConfig.minSimilarity
            )
            return output.text
        } catch {
            // Rescoring is an enhancement, never load-bearing — the same
            // "never fails the dictation" contract AI polish already has
            // (ADR 0003). A failed rescoring attempt falls back to the
            // original transcript silently.
            Log.asr.error("Vocabulary rescoring failed, using original transcript: \(error.localizedDescription, privacy: .public)")
            return transcript
        }
    }
}
