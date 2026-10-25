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
    static let modelVariant = "large-v3-v20240930_turbo_632MB"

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
    private let modelsDirectory: URL

    init(
        modelsDirectory: URL = WhisperKitTranscriptionEngine.modelDirectory,
        download: @escaping Downloader = WhisperKitTranscriptionEngine.downloadModel,
        load: @escaping Loader = WhisperKitTranscriptionEngine.loadModel
    ) {
        self.modelsDirectory = modelsDirectory
        self.download = download
        self.load = load
    }

    /// Loads the model from disk whenever a complete copy is there — the folder
    /// this process resolved earlier, or the one an earlier launch downloaded —
    /// so Whisper starts without a network. A failure to load that copy is
    /// rethrown as is: downloading would not replace files the Hub client
    /// considers current. Downloads only when no complete copy exists.
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard pipe == nil else { return }
        Log.asr.info("Loading Whisper large-v3-turbo model")
        if let localFolder = localModelFolder() {
            resolvedModelFolder = localFolder
            pipe = try await load(localFolder)
            return
        }
        try Task.checkCancellation()
        let modelFolder: URL
        do {
            modelFolder = try await download(progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ModelDownloadFailed(underlying: error)
        }
        resolvedModelFolder = modelFolder
        pipe = try await load(modelFolder)
    }

    private func localModelFolder() -> URL? {
        if let resolvedModelFolder, WhisperModelFolder.isComplete(resolvedModelFolder) {
            return resolvedModelFolder
        }
        return WhisperModelFolder.existing(variant: Self.modelVariant, downloadBase: modelsDirectory)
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

    /// `terms` is **not applied** to Whisper: `DecodingOptions.promptTokens`
    /// is WhisperKit's decode-time vocabulary hint, but it is not safe to use
    /// yet. Before WhisperKit 1.1.0 any non-empty prompt made `pipe.transcribe`
    /// return an empty transcript with no error (upstream
    /// `argmax-oss-swift#372`), and an empty transcript makes
    /// `DictationCoordinator` skip insertion, silently losing the dictation.
    /// 1.1.0 fixed that for plain decoding, but `Tools/ValidationHarness`'s
    /// `whisper-prompt-matrix` still finds two failures on the pinned version:
    /// with word timestamps on (confidence highlighting) short utterances come
    /// back empty again, and short or off-language term lists corrupt Dutch and
    /// German output (merged and repeated words). Re-enable only when that
    /// matrix is clean with and without `--word-timestamps`, then flip
    /// `TranscriptionEngineKind.supports(.vocabulary)` for `.whisper` too.
    /// Parakeet and Nemotron boost through CTC rescoring and Apple Speech
    /// through `contextualStrings`; neither is affected.
    ///
    /// `includeWordConfidence` (M34) sets `DecodingOptions.wordTimestamps` —
    /// off by default, since it's a real (if measured-small,
    /// `docs/RESEARCH.md`'s M33 third entry) extra decode step this engine
    /// otherwise never needs. When on, each `WordTiming` becomes one
    /// `TokenTiming`; `tokenId` uses the word's first subword token since
    /// `TokenTiming` models one ID per entry and a word can span several —
    /// only `confidence`/timing are meaningful for this feature, not the ID.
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

    static var modelDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Only known this process if `prepare()` has already succeeded once —
    /// otherwise `nil`, and `removeDownload` falls back to whatever
    /// `ModelManager` last persisted (see the protocol's doc comment).
    var modelDirectory: URL? {
        resolvedModelFolder
    }

    var hasModelFilesOnDisk: Bool {
        modelFolderToRemove(knownDirectory: nil).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The folder this process resolved, else the persisted one, else whatever
    /// an earlier launch left in the WhisperKit repo layout — but only if it
    /// lies inside the Models directory once symlinks are resolved.
    private func modelFolderToRemove(knownDirectory: URL?) -> URL? {
        guard let candidate = resolvedModelFolder ?? knownDirectory
            ?? WhisperModelFolder.anyExisting(variant: Self.modelVariant, downloadBase: modelsDirectory)
        else { return nil }
        guard let folder = WhisperModelFolder.deletable(candidate, under: modelsDirectory) else {
            Log.asr.error("Refusing to remove a Whisper folder outside the Models directory: \(candidate.path, privacy: .private)")
            return nil
        }
        return folder
    }

    /// Keeps `resolvedModelFolder`: the files are untouched, and
    /// `modelDirectory` should keep reporting where they are.
    func unload() async {
        await pipe?.unloadModels()
        pipe = nil
    }

    /// Deletes the downloaded model's files and resets in-memory state so
    /// `isReady` becomes false again. `resolvedModelFolder` (this process)
    /// takes priority, then `knownDirectory` (persisted from a prior
    /// process), then the variant folder an earlier launch left in WhisperKit's
    /// repo layout under the Models directory. No-ops if none exists, so it
    /// never deletes a path that isn't this model's.
    func removeDownload(knownDirectory: URL?) async throws {
        pipe = nil
        guard let directory = modelFolderToRemove(knownDirectory: knownDirectory) else { return }
        resolvedModelFolder = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
