import FluidAudio
import Foundation
import WhisperKit

/// The multilingual transcription engine option (ADR 0002): Whisper
/// large-v3-turbo via WhisperKit, for languages Parakeet v3 doesn't cover.
///
/// The model (~1.5 GB) downloads lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the other backends.
actor WhisperKitTranscriptionEngine: TranscriptionEngine {
    /// Argmax's `large-v3-turbo`, quantized (`_632MB`). **M47 (2026-07-24)**
    /// switched from the full-precision `large-v3-v20240930_turbo` (~1.5 GB)
    /// after verifying via `Tools/ValidationHarness` that this quant produces
    /// byte-identical transcripts at ~40% the disk — same WER, and the
    /// confidence signal (`wordTimestamps`, M34) and vocabulary prompt-tokens
    /// (M22/M38, tokenizer-level) are unchanged because the model output and
    /// bundled tokenizer are identical. See `docs/M47-MODEL-LANDSCAPE.md`.
    private static let modelVariant = "large-v3-v20240930_turbo_632MB"

    private var pipe: WhisperKit?
    /// The real folder `WhisperKit.download` resolved and downloaded into —
    /// captured the moment it's known, since WhisperKit derives this
    /// dynamically (a HuggingFace file-listing search to disambiguate the
    /// variant path) rather than from a static formula the way Parakeet's
    /// folder name can be. Only known once `prepare()` has succeeded at
    /// least once *in this process*; `ModelManager` persists it via
    /// `modelDirectory` so `removeDownload` still has it after a relaunch
    /// that never calls `prepare()` again.
    private var resolvedModelFolder: URL?

    var isReady: Bool {
        pipe != nil
    }

    /// Fetches the model files (a network round trip even when they are
    /// already on disk) and returns their folder.
    typealias Downloader = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> URL
    typealias Loader = @Sendable (_ modelFolder: URL) async throws -> WhisperKit

    private let download: Downloader
    private let load: Loader

    init(
        download: @escaping Downloader = WhisperKitTranscriptionEngine.downloadModel,
        load: @escaping Loader = WhisperKitTranscriptionEngine.loadModel
    ) {
        self.download = download
        self.load = load
    }

    /// Downloads only when the files aren't already known to be on disk: after
    /// `unload()` the folder this process resolved earlier is reused as is, so
    /// switching back to Whisper works offline.
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard pipe == nil else { return }
        Log.asr.info("Loading Whisper large-v3-turbo model")
        let modelFolder: URL = if let resolvedModelFolder, FileManager.default.fileExists(atPath: resolvedModelFolder.path) {
            resolvedModelFolder
        } else {
            try await download(progress)
        }
        resolvedModelFolder = modelFolder
        pipe = try await load(modelFolder)
    }

    nonisolated static func downloadModel(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await WhisperKit.download(variant: modelVariant, downloadBase: modelDirectory) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
    }

    nonisolated static func loadModel(from modelFolder: URL) async throws -> WhisperKit {
        try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .none,
            download: false
        ))
    }

    /// `terms` (M22, "ASR-level custom vocabulary") is **not applied** for
    /// this engine — see the M52 fix below. `includeWordConfidence` (M34)
    /// sets `DecodingOptions.wordTimestamps` — off by default, since it's a
    /// real (if measured-small, `docs/RESEARCH.md`'s M33 third entry) extra
    /// decode step this engine otherwise never needs. When on, each
    /// `WordTiming` becomes one `TokenTiming`; `tokenId` uses the word's
    /// first subword token since `TokenTiming` models one ID per entry and a
    /// word can span several — only `confidence`/timing are meaningful for
    /// this feature, not the ID.
    ///
    /// `terms` was originally wired to `DecodingOptions.promptTokens` —
    /// WhisperKit's native decode-time vocabulary hint (M22/M38) — but a
    /// real, severe upstream bug found while building M52's ambient-
    /// vocabulary gauntlet makes that unsafe to call: setting
    /// `promptTokens` at all (any non-empty value, regardless of content)
    /// reliably makes `pipe.transcribe` return an **empty transcript**, no
    /// thrown error, on the shipped `large-v3-v20240930_turbo_632MB`
    /// variant — confirmed with this app's own existing M44 vocabulary
    /// list, not something M52's new corpus introduced. Root-caused
    /// upstream (`argmaxinc/argmax-oss-swift#372`): `TextDecoder.
    /// decodeText`'s early-exit checks (EOT-completion, `
    /// firstTokenLogProbThreshold`) don't distinguish the forced-fed
    /// `<|startofprev|>`-prefixed prompt tokens from real sampled output,
    /// so a model that predicts `<|endoftext|>` at any mid-prompt position
    /// ends the segment before a single audio token decodes — the
    /// reference Python implementation only starts those checks at
    /// `sample_begin`, after the forced prefill. A fix exists upstream
    /// (argmax-oss-swift PR #497) but is unmerged/unreleased as of this
    /// writing. Downstream in this app, an empty transcript makes
    /// `DictationCoordinator` silently skip insertion entirely — so until
    /// the upstream fix ships, calling `promptTokens` here means **every**
    /// Whisper dictation with any saved vocabulary term silently produces
    /// nothing. Disabling the call (this fix) trades "Whisper ignores
    /// vocabulary hints" for "Whisper never silently eats a dictation" —
    /// `TranscriptionEngineKind.supports(.vocabulary)` reports `false` for
    /// `.whisper` accordingly, so the Settings/onboarding badge reflects
    /// this honestly instead of promising a hint that no longer fires.
    /// Parakeet/Nemotron's CTC-based rescoring and Apple Speech's
    /// `contextualStrings` are unaffected — this bug is specific to
    /// WhisperKit's own prompt-conditioning mechanism. Re-enable once the
    /// upstream fix ships in a released version; full detail in
    /// `docs/M52-AMBIENT-VOCAB-REPORT.md`.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        guard let pipe else { throw TranscriptionError.notReady }
        var options = DecodingOptions(language: language.isoCode, detectLanguage: language.isoCode == nil)
        options.wordTimestamps = includeWordConfidence
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let rawText = results.map(\.text).joined(separator: " ")
        // Defends against Whisper's own repetition-loop hallucination
        // failure mode (docs/RESEARCH.md's M31 entry) — not needed by the
        // other engines' TDT architecture, so this stays local to this
        // engine rather than joining the shared enhancement pipeline.
        let text = WhisperHallucinationFilter.collapseRepetitionLoops(rawText)
        // Only meaningful when auto-detecting — when a language was already
        // specified, `results.first?.language` just echoes it back.
        let detected = language.isoCode == nil ? results.first?.language : nil
        let timings = includeWordConfidence ? Self.tokenTimings(from: results) : nil
        return Transcript(text: text, detectedLanguageCode: detected, tokenTimings: timings)
    }

    private nonisolated static func tokenTimings(from results: [TranscriptionResult]) -> [TokenTiming] {
        results.flatMap(\.segments).compactMap(\.words).flatMap { words in
            words.map { word in
                TokenTiming(
                    token: word.word, tokenId: word.tokens.first ?? -1,
                    startTime: TimeInterval(word.start), endTime: TimeInterval(word.end), confidence: word.probability
                )
            }
        }
    }

    private static var modelDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Only known this process if `prepare()` has already succeeded once —
    /// otherwise `nil`, and `removeDownload` falls back to whatever
    /// `ModelManager` last persisted (see the protocol's doc comment).
    var modelDirectory: URL? {
        resolvedModelFolder
    }

    /// Keeps `resolvedModelFolder`: the files are untouched, and
    /// `modelDirectory` should keep reporting where they are.
    func unload() async {
        await pipe?.unloadModels()
        pipe = nil
    }

    /// Deletes the downloaded model's files and resets in-memory state so
    /// `isReady` becomes false again. `resolvedModelFolder` (this process)
    /// takes priority; falls back to `knownDirectory` (persisted from a
    /// prior process) only when this process never resolved its own — and
    /// no-ops rather than guessing if neither is known, since a wrong path
    /// could delete something that isn't actually this model's files.
    func removeDownload(knownDirectory: URL?) async throws {
        pipe = nil
        guard let directory = resolvedModelFolder ?? knownDirectory else { return }
        resolvedModelFolder = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
