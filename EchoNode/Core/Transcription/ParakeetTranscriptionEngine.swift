import FluidAudio
import Foundation

/// The default transcription engine (ADR 0002): Parakeet TDT 0.6B v3 via
/// FluidAudio, running on the Neural Engine.
///
/// Models (~634 MB) download lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the Silero VAD model.
///
/// One type serves both TDT v3 and Parakeet Ultra (a post-training of the same
/// architecture): FluidAudio selects the weights by `AsrModelVersion`, and
/// everything else (tokenizer, decoding, token timings) is shared.
actor ParakeetTranscriptionEngine: TranscriptionEngine {
    enum Model {
        case v3
        case ultra

        var version: AsrModelVersion {
            switch self {
            case .v3: .v3
            case .ultra: .ultra
            }
        }

        var repo: Repo {
            switch self {
            case .v3: .parakeetV3
            case .ultra: .parakeetUltra
            }
        }
    }

    private let model: Model
    private var manager: AsrManager?

    init(model: Model = .v3) {
        self.model = model
    }

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard manager == nil else { return }
        Log.asr.info("Loading Parakeet model \(self.model.repo.folderName, privacy: .public)")
        let models = try await AsrModels.downloadAndLoad(
            to: Self.downloadDirectoryPlaceholder,
            version: model.version
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        manager = AsrManager(config: .default, models: models)
    }

    /// `terms` is ignored here — Parakeet's own vocabulary boosting (M22)
    /// runs post-hoc via `VocabularyBooster`, outside this call, using the
    /// `tokenTimings` this method already returns. See `TranscriptionEngine
    /// .transcribe(_:language:terms:)`'s doc comment for why.
    ///
    /// A **fresh** `TdtDecoderState` per call (M25 review fix): the state
    /// carries the RNN-T predictor's LSTM hidden/cell state and last token —
    /// continuity meant for consecutive windows of *one* audio stream, which
    /// FluidAudio's own CLI accordingly re-creates per independent
    /// transcription (every `TdtDecoderState.make` call site there sits
    /// immediately before its one `transcribe` call). This engine previously
    /// created it once in `prepare()` and carried it across dictations,
    /// silently conditioning each dictation's first tokens on the *previous*
    /// dictation's final linguistic context.
    ///
    /// `includeWordConfidence` is ignored — `tokenTimings` (which already
    /// carries `confidence`) is always populated below, since M22's
    /// vocabulary boosting already needs it regardless of M34's toggle.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        guard let manager else { throw TranscriptionError.notReady }
        var state = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
        let hint = language.isoCode.flatMap { Language(rawValue: $0) }
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
        guard model == .ultra else {
            return Transcript(text: result.text, tokenTimings: result.tokenTimings)
        }
        return Self.strippingUnknownToken(text: result.text, tokenTimings: result.tokenTimings)
    }

    /// Ultra emits the vocabulary's `<unk>` marker where the text has a
    /// character it lacks (about 2% of real-speech clips in the harness
    /// audition); v3 almost never does. Dropped from the text and from the
    /// timings so vocabulary rescoring still lines up with the words. The
    /// marker can also stand in for a whole misheard word, so the text can
    /// come out one word short, and that word's confidence is gone with its
    /// timing.
    nonisolated static func strippingUnknownToken(text: String, tokenTimings: [TokenTiming]?) -> Transcript {
        Transcript(
            text: UnknownTokenFilter.strip(text),
            tokenTimings: tokenTimings?.filter { !UnknownTokenFilter.isMarker($0.token) }
        )
    }

    /// Always knowable — computed purely from public FluidAudio API, no
    /// captured runtime state needed. Ignores `knownDirectory` (the
    /// persisted fallback other engines need) entirely.
    var modelDirectory: URL? {
        actualModelDirectory
    }

    var hasModelFilesOnDisk: Bool {
        FileManager.default.fileExists(atPath: actualModelDirectory.path)
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }

    /// Deletes the actual downloaded model files (see `actualModelDirectory`)
    /// and resets in-memory state so `isReady` becomes false again. A wrong
    /// guess here would delete or fail to delete real user data, so this
    /// only ever touches the one directory `AsrModels` itself would use —
    /// never `downloadDirectoryPlaceholder` or `knownDirectory`.
    func removeDownload(knownDirectory _: URL?) async throws {
        manager = nil
        let directory = actualModelDirectory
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
    private nonisolated var actualModelDirectory: URL {
        Self.downloadDirectoryPlaceholder.deletingLastPathComponent()
            .appendingPathComponent(model.repo.folderName)
    }
}
