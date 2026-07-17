import FluidAudio
import Foundation
import Observation

/// Owns the download/load lifecycle of the auxiliary CTC model (M22, "ASR-
/// level custom vocabulary") — a separate ~97.5 MB Parakeet CTC 110M encoder
/// used only for acoustic vocabulary matching, alongside whichever primary
/// engine (Parakeet or Nemotron) actually transcribed. Deliberately NOT part
/// of `ModelManager`/`TranscriptionEngineKind`: this isn't a selectable
/// transcription engine a user picks between, it's an opt-in auxiliary model
/// that augments whichever engine is already active — see
/// `docs/RESEARCH.md`'s M22 entries for why the two mechanisms (this CTC
/// pipeline for Parakeet/Nemotron, WhisperKit's native `promptTokens` for
/// Whisper) don't share one download surface.
@MainActor @Observable final class VocabularyBoostingModel {
    private(set) var status: ModelStatus = .notDownloaded
    private(set) var ctcModels: CtcModels?
    private(set) var spotter: CtcKeywordSpotter?

    var isReady: Bool {
        ctcModels != nil
    }

    /// Downloads (if needed) and loads the CTC model. No fractional
    /// progress is available — FluidAudio's `CtcModels.downloadAndLoad`
    /// exposes no progress callback, unlike `AsrModels`/`WhisperKit`'s
    /// download APIs — so `status` only ever reports `.downloading(progress: 0)`
    /// while in flight; the Vocabulary settings tab shows an indeterminate
    /// spinner rather than a percentage for this one model.
    func prepare() async {
        guard ctcModels == nil else { return }
        status = .downloading(progress: 0)
        do {
            let models = try await CtcModels.downloadAndLoad(to: Self.modelDirectory)
            ctcModels = models
            spotter = CtcKeywordSpotter(models: models, blankId: models.vocabulary.count)
            status = .ready
        } catch {
            Log.asr.error("Failed to prepare vocabulary-boosting CTC model: \(error.localizedDescription, privacy: .public)")
            status = .failed(String(localized: "Download failed — check your internet connection and try again."))
        }
    }

    /// Deletes the downloaded CTC model files and resets in-memory state.
    /// Refuses while a download is actively in progress, matching
    /// `ModelManager.removeDownload`'s same guard.
    func removeDownload() {
        if case .downloading = status {
            return
        }
        ctcModels = nil
        spotter = nil
        status = .notDownloaded
        guard FileManager.default.fileExists(atPath: Self.modelDirectory.path) else { return }
        do {
            try FileManager.default.removeItem(at: Self.modelDirectory)
        } catch {
            Log.asr.error("Failed to remove vocabulary-boosting CTC model files: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Same root every other EchoNode-managed model downloads into
    /// (`ModelStorage`'s doc comment: "a user only has one folder to check
    /// disk usage or clear"), plus the CTC variant's own repo folder name —
    /// mirrors `NemotronStreamingEngine.modelsRoot`'s pattern.
    private static var modelDirectory: URL {
        ModelStorage.appSupportDirectory
            .appending(path: "Models", directoryHint: .isDirectory)
            .appendingPathComponent(CtcModelVariant.ctc110m.repo.folderName, isDirectory: true)
    }
}
