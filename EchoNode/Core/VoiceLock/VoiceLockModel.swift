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
    private(set) var status: ModelStatus = .notDownloaded
    private(set) var isReady = false
    private let diarizer = VoiceLockDiarizer()
    private var inFlightPrepare: Task<Void, Never>?

    /// Downloads (if needed) and loads the diarizer models. No fractional
    /// progress is available from `DiarizerModels.download` (same
    /// limitation `VocabularyBoostingModel.prepare`'s doc comment notes for
    /// its own FluidAudio download call) — `status` only ever reports
    /// `.downloading(progress: 0)` while in flight.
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
        status = .downloading(progress: 0)
        do {
            let models = try await DiarizerModels.download()
            await diarizer.initialize(models: models)
            isReady = true
            status = .ready
        } catch {
            Log.asr.error("Failed to prepare voice-lock diarizer models: \(error.localizedDescription, privacy: .public)")
            status = .failed(String(localized: "Download failed — check your internet connection and try again."))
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

    /// Deletes the downloaded diarizer model files and resets in-memory
    /// state. Refuses while a download is actively in progress, matching
    /// `VocabularyBoostingModel.removeDownload`'s same guard. Does not
    /// touch any enrolled embedding — that's `VoiceEnrollmentStore`'s own,
    /// separate concern.
    func removeDownload() async {
        if case .downloading = status {
            return
        }
        guard inFlightPrepare == nil else { return }
        await diarizer.reset()
        isReady = false
        status = .notDownloaded
        guard FileManager.default.fileExists(atPath: DiarizerModels.defaultModelsDirectory().path) else { return }
        do {
            try FileManager.default.removeItem(at: DiarizerModels.defaultModelsDirectory())
        } catch {
            Log.asr.error("Failed to remove voice-lock diarizer model files: \(error.localizedDescription, privacy: .public)")
        }
    }
}
