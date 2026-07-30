import FluidAudio

/// Owns FluidAudio's `DiarizerManager` and runs speaker-embedding extraction
/// on its own actor executor, off the main thread (M60 fix, `docs/AUDIT
/// -2026-07-30.md` §2.3).
///
/// `DiarizerManager.extractSpeakerEmbedding` is a plain synchronous call —
/// verified by reading FluidAudio's source, not assumed: `DiarizerManager`
/// is a bare `final class` (not `Sendable`, no actor isolation of its own),
/// and its `EmbeddingExtractor.getEmbeddings` calls the *synchronous*
/// `MLModel.prediction(from:options:)` (no `await`), unlike this app's
/// other FluidAudio-backed CTC pipeline (`VocabularyBooster`/`CtcKeywordSpotter`),
/// which uses CoreML's real `async` prediction API and therefore genuinely
/// suspends instead of blocking. Calling `extractSpeakerEmbedding` straight
/// from `@MainActor` (as `VoiceLockModel` used to) blocked the app's own
/// main thread for the full inference duration on every voice-lock-gated
/// dictation — worse the longer the recording (up to the 20-minute cap).
///
/// This actor is EchoNode's own confinement boundary for that non-Sendable
/// manager — the same shape `ParakeetTranscriptionEngine`/
/// `NemotronStreamingEngine` already use for their own heavy synchronous
/// CoreML engines, just applied to voice lock's smaller diarizer model
/// instead of a full ASR engine.
actor VoiceLockDiarizer {
    private var manager: DiarizerManager?

    var isReady: Bool {
        manager != nil
    }

    /// `models` (`DiarizerModels`) is `Sendable` — verified in FluidAudio's
    /// source — so it crosses into this actor safely; `DiarizerManager`
    /// itself is constructed here, inside the actor, and never leaves it.
    func initialize(models: DiarizerModels) {
        let manager = DiarizerManager(config: .default)
        manager.initialize(models: models)
        self.manager = manager
    }

    func embedding(from samples: [Float]) -> [Float]? {
        guard let manager else { return nil }
        return try? manager.extractSpeakerEmbedding(from: samples)
    }

    func reset() {
        manager = nil
    }
}
