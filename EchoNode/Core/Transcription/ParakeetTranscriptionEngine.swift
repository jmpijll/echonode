import FluidAudio
import Foundation

/// The default transcription engine (ADR 0002): Parakeet TDT 0.6B v3 via
/// FluidAudio, running on the Neural Engine.
///
/// Models (~634 MB) download lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the Silero VAD model.
actor ParakeetTranscriptionEngine: TranscriptionEngine {
    private var manager: AsrManager?
    private var decoderState: TdtDecoderState?

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard manager == nil else { return }
        Log.asr.info("Loading Parakeet TDT v3 model")
        let models = try await AsrModels.downloadAndLoad(
            to: Self.downloadDirectoryPlaceholder,
            version: .v3
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        let manager = AsrManager(config: .default, models: models)
        self.manager = manager
        decoderState = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
    }

    /// `terms` is ignored here — Parakeet's own vocabulary boosting (M22)
    /// runs post-hoc via `VocabularyBooster`, outside this call, using the
    /// `tokenTimings` this method already returns. See `TranscriptionEngine
    /// .transcribe(_:language:terms:)`'s doc comment for why.
    func transcribe(_ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm]) async throws -> Transcript {
        guard let manager, var state = decoderState else { throw TranscriptionError.notReady }
        let hint = language.isoCode.flatMap { Language(rawValue: $0) }
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
        decoderState = state
        return Transcript(text: result.text, tokenTimings: result.tokenTimings)
    }

    /// Always knowable — computed purely from public FluidAudio API, no
    /// captured runtime state needed. Ignores `knownDirectory` (the
    /// persisted fallback other engines need) entirely.
    var modelDirectory: URL? {
        Self.actualModelDirectory
    }

    /// Deletes the actual downloaded model files (see `actualModelDirectory`)
    /// and resets in-memory state so `isReady` becomes false again. A wrong
    /// guess here would delete or fail to delete real user data, so this
    /// only ever touches the one directory `AsrModels` itself would use —
    /// never `downloadDirectoryPlaceholder` or `knownDirectory`.
    func removeDownload(knownDirectory _: URL?) async throws {
        manager = nil
        decoderState = nil
        let directory = Self.actualModelDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// `AsrModels` derives the real model folder from this URL's *parent*
    /// directory (it discards the last path component and substitutes its
    /// own repo-specific folder name) — this is only ever passed *in* to
    /// `AsrModels.downloadAndLoad(to:)`, so the last segment here is a
    /// placeholder, not a real path: the parent is what actually matters,
    /// landing on `ModelStorage.appSupportDirectory/Models`. See
    /// `actualModelDirectory` below for where files really end up.
    private nonisolated static var downloadDirectoryPlaceholder: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models/parakeet", directoryHint: .notDirectory)
    }

    /// Where `AsrModels.download(to:)`/`.downloadAndLoad(to:)` actually
    /// write files — NOT `downloadDirectoryPlaceholder` above. `AsrModels`'s
    /// own `repoPath(from:version:)` (private, so replicated here using
    /// only public API) derives the real folder from that placeholder's
    /// *parent* plus the model's HuggingFace repo folder name
    /// (`Repo.parakeetV3.folderName`) — empirically confirmed to resolve
    /// to `Models/parakeet-tdt-0.6b-v3` (461 MB, verified via `du`/`find`
    /// on the owner's machine; see docs/HANDOFF.md's M13 section).
    private nonisolated static var actualModelDirectory: URL {
        downloadDirectoryPlaceholder.deletingLastPathComponent()
            .appendingPathComponent(Repo.parakeetV3.folderName)
    }
}
