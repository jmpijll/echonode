@testable import EchoNode
import FluidAudio
import Testing

/// Only the safe no-op guards are unit-testable without a real downloaded
/// CTC model — the actual rescoring path needs live CoreML inference (M22,
/// see `docs/RESEARCH.md`). These guards are exactly what keeps a
/// not-yet-downloaded or disabled setup from ever touching the transcript,
/// so they're worth covering directly.
@MainActor
struct VocabularyBoosterTests {
    @Test func emptyTermsReturnsTheTranscriptUnchanged() async {
        let model = VocabularyBoostingModel()
        let result = await VocabularyBooster.rescore(
            transcript: "hello world", tokenTimings: nil, audioSamples: [], terms: [], model: model
        )
        #expect(result == "hello world")
    }

    @Test func nilTokenTimingsReturnsTheTranscriptUnchanged() async {
        let model = VocabularyBoostingModel()
        let terms = [VocabularyBoostTerm(text: "NVIDIA", aliases: [])]
        let result = await VocabularyBooster.rescore(
            transcript: "hello world", tokenTimings: nil, audioSamples: [], terms: terms, model: model
        )
        #expect(result == "hello world")
    }

    @Test func emptyTokenTimingsReturnsTheTranscriptUnchanged() async {
        let model = VocabularyBoostingModel()
        let terms = [VocabularyBoostTerm(text: "NVIDIA", aliases: [])]
        let result = await VocabularyBooster.rescore(
            transcript: "hello world", tokenTimings: [], audioSamples: [], terms: terms, model: model
        )
        #expect(result == "hello world")
    }

    @Test func modelNotYetPreparedReturnsTheTranscriptUnchanged() async {
        // A fresh VocabularyBoostingModel has never downloaded/loaded the
        // CTC model — ctcModels/spotter are both nil, the same state as
        // right after the "Enable vocabulary boosting" toggle flips on but
        // before the download finishes.
        let model = VocabularyBoostingModel()
        let terms = [VocabularyBoostTerm(text: "NVIDIA", aliases: [])]
        let timings = [TokenTiming(token: "hello", tokenId: 0, startTime: 0, endTime: 0.5, confidence: 1)]
        let result = await VocabularyBooster.rescore(
            transcript: "hello world", tokenTimings: timings, audioSamples: [0.0], terms: terms, model: model
        )
        #expect(result == "hello world")
    }
}
