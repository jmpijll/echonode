import FluidAudio
import Foundation
import Observation

/// Owns the download/load lifecycle of the auxiliary CTC model (ASR-level
/// custom vocabulary) — a separate ~97.5 MB Parakeet CTC 110M encoder
/// used only for acoustic vocabulary matching, alongside whichever primary
/// engine (Parakeet or Nemotron) actually transcribed. Deliberately NOT part
/// of `ModelManager`/`TranscriptionEngineKind`: this isn't a selectable
/// transcription engine a user picks between, it's an opt-in auxiliary model
/// that augments whichever engine is already active, so the two mechanisms
/// (this CTC pipeline for Parakeet/Nemotron, WhisperKit's native
/// `promptTokens` for Whisper) don't share one download surface.
@MainActor @Observable final class VocabularyBoostingModel {
    /// Everything boosting needs, loaded together or not at all — readiness
    /// is the existence of this value, so no half-loaded combination (models
    /// without a tokenizer) can ever read as ready.
    struct Loaded {
        let ctcModels: CtcModels
        let spotter: CtcKeywordSpotter
        /// Loaded once alongside the spotter — the tokenizer is immutable and
        /// depends only on the model directory, so `VocabularyBooster` needn't
        /// re-parse `tokenizer.json` from disk on every boosted dictation.
        let tokenizer: CtcTokenizer
    }

    private(set) var status: ModelStatus = .notDownloaded
    private var loaded: Loaded?
    /// Changes whenever a model is loaded or dropped; part of the key the
    /// cached rescorer is valid for.
    private(set) var loadGeneration = 0
    /// The rescorer built from the current terms and `loaded`, reused across
    /// dictations. Dropped whenever `loaded` changes and when an engine is
    /// unloaded (`invalidateRescorerCache`).
    @ObservationIgnored let rescorerCache = VocabularyBooster.RescorerCache()
    private let load: () async throws -> Loaded

    var ctcModels: CtcModels? {
        loaded?.ctcModels
    }

    var spotter: CtcKeywordSpotter? {
        loaded?.spotter
    }

    var tokenizer: CtcTokenizer? {
        loaded?.tokenizer
    }

    init(load: @escaping () async throws -> Loaded = VocabularyBoostingModel.downloadAndLoad) {
        self.load = load
    }

    /// In-flight prepare — the launch-time restore and a Vocabulary-tab visit
    /// would otherwise overlap and start two concurrent downloads of the same
    /// files; same dedup shape as `ModelManager.inFlightPrepares`.
    private var inFlightPrepare: Task<Void, Never>?

    var isReady: Bool {
        loaded != nil
    }

    /// Downloads (if needed) and loads the CTC model. No fractional
    /// progress is available — FluidAudio's `CtcModels.downloadAndLoad`
    /// exposes no progress callback, unlike `AsrModels`/`WhisperKit`'s
    /// download APIs — so `status` only ever reports `.downloading(progress: 0)`
    /// while in flight; the Vocabulary settings tab shows an indeterminate
    /// spinner rather than a percentage for this one model.
    ///
    /// Called from three places: the enable toggle, `AppDependencies`' launch
    /// task when the setting is already on (otherwise a relaunch would leave
    /// this model unloaded — and rescoring silently inert — until the user
    /// toggled the setting off and on again), and the Vocabulary tab's `.task`
    /// (self-heal, so the tab's status row is also a retry point).
    func prepare() async {
        if let inFlightPrepare {
            return await inFlightPrepare.value
        }
        guard loaded == nil else { return }
        let task = Task { await runPrepare() }
        inFlightPrepare = task
        await task.value
        inFlightPrepare = nil
    }

    private func runPrepare() async {
        status = .downloading(progress: 0)
        do {
            loaded = try await load()
            invalidateRescorerCache()
            loadGeneration += 1
            status = .ready
        } catch {
            Log.asr.error("Failed to prepare vocabulary-boosting CTC model: \(error.localizedDescription, privacy: .public)")
            status = .failed(String(localized: "Download failed — check your internet connection and try again."))
        }
    }

    /// The tokenizer must come from `modelDirectory` — where
    /// `downloadAndLoad(to:)` just put the files — not FluidAudio's own
    /// unrelated default cache location, which is empty on a machine that
    /// never populated it.
    ///
    /// Repair metadata before the SDK checks bundle completeness. A missing
    /// vocabulary must not trigger a full model download on its own.
    private static func downloadAndLoad() async throws -> Loaded {
        let repair = CtcSidecarRepair(directory: modelDirectory)
        if FileManager.default.fileExists(atPath: modelDirectory.path) {
            try await repair.repairIfNeeded()
        }
        var models = try await CtcModels.downloadAndLoad(to: modelDirectory)
        // The SDK can replace the whole directory while recovering a damaged
        // bundle. Reload its in-memory vocabulary if the verified file changed.
        let repairedAfterLoad = try await repair.repairIfNeeded()
        if repairedAfterLoad.contains(.vocabulary) {
            models = try await CtcModels.loadDirect(from: modelDirectory)
        }
        let spotter = CtcKeywordSpotter(models: models, blankId: models.vocabulary.count)
        let tokenizer = try await CtcTokenizer.load(from: modelDirectory)
        return Loaded(ctcModels: models, spotter: spotter, tokenizer: tokenizer)
    }

    func streamingVocabulary(_ terms: [VocabularyBoostTerm]) -> (CustomVocabularyContext, CtcModels)? {
        guard let loaded else { return nil }
        let encoded = terms.compactMap { term -> CustomVocabularyTerm? in
            let ids = loaded.tokenizer.encode(term.text)
            guard !ids.isEmpty else { return nil }
            return CustomVocabularyTerm(text: term.text, aliases: term.aliases.isEmpty ? nil : term.aliases, ctcTokenIds: ids)
        }
        guard !encoded.isEmpty else { return nil }
        let floor = max(0.70, ContextBiasingConstants.rescorerConfig(forVocabSize: encoded.count).minSimilarity)
        return (CustomVocabularyContext(terms: encoded, minSimilarity: floor), loaded.ctcModels)
    }

    func invalidateRescorerCache() {
        rescorerCache.invalidate()
    }

    /// Deletes the downloaded CTC model files and resets in-memory state.
    /// Refuses while a download is actively in progress, matching
    /// `ModelManager.removeDownload`'s same guard.
    func removeDownload() {
        if case .downloading = status {
            return
        }
        guard inFlightPrepare == nil else { return }
        loaded = nil
        invalidateRescorerCache()
        loadGeneration += 1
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
    /// mirrors `NemotronStreamingEngine.modelsRoot`'s pattern. Not
    /// `private`: `VocabularyBooster` passes this same directory to
    /// `VocabularyRescorer.create(ctcModelDirectory:)`.
    static var modelDirectory: URL {
        ModelStorage.appSupportDirectory
            .appending(path: "Models", directoryHint: .isDirectory)
            .appendingPathComponent(CtcModelVariant.ctc110m.repo.folderName, isDirectory: true)
    }
}
