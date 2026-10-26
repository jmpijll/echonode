import FluidAudio
import Foundation
import Observation

/// Owns the download/load lifecycle of the speaker-embedding models (M51,
/// "voice lock") — the same `pyannote_segmentation` + `wespeaker_v2`
/// CoreML models FluidAudio's own diarization already ships, small (well
/// under any ASR engine this app downloads) and unrelated to which
/// transcription engine is selected. Deliberately NOT part of
/// `ModelManager`/`TranscriptionEngineKind`, the same reasoning
/// `VocabularyBoostingModel`'s doc comment gives for its own CTC model:
/// this isn't a selectable transcription engine, it's an opt-in auxiliary
/// model. See `docs/M51-VOICELOCK-REPORT.md` for the accuracy data behind
/// building this at all.
///
/// The actual `DiarizerManager` lives in `VoiceLockDiarizer` (a separate
/// actor, M60 fix) — not here — so extraction runs off the main thread;
/// see that type's doc comment for why. `isReady` is mirrored onto this
/// MainActor type as a plain `Bool` because the actor's own state can't be
/// read synchronously from a computed property.
@MainActor @Observable final class VoiceLockModel {
    private(set) var isReady = false
    private let diarizer = VoiceLockDiarizer()
    private var inFlightPrepare: Task<Void, Never>?

    /// Downloads (if needed) and loads the diarizer models. A failure is
    /// logged and leaves `isReady` false, so callers treat voice lock as
    /// unavailable.
    func prepare() async {
        if let inFlightPrepare {
            return await inFlightPrepare.value
        }
        guard !isReady else { return }
        let task = Task { await runPrepare() }
        inFlightPrepare = task
        await task.value
        inFlightPrepare = nil
    }

    private func runPrepare() async {
        do {
            let models = try await DiarizerModels.download()
            await diarizer.initialize(models: models)
            isReady = true
        } catch {
            Log.asr.error("Failed to prepare voice-lock diarizer models: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Extracts a 256-dimensional speaker embedding from (ideally VAD-
    /// trimmed, see `VoiceLockGate`'s doc comment) dictation samples — used
    /// both for enrollment and for every subsequent dictation's
    /// verification check. Runs on `VoiceLockDiarizer`'s own actor, off the
    /// main thread. `nil` if the models aren't loaded or extraction fails;
    /// callers treat that as "can't verify," never as "verification
    /// failed," per `VoiceLockGate`'s doc comment.
    func embedding(from samples: [Float]) async -> [Float]? {
        guard isReady else { return nil }
        return await diarizer.embedding(from: samples)
    }
}
