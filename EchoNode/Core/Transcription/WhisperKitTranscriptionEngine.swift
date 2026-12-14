import FluidAudio
import Foundation
import WhisperKit

/// The multilingual transcription engine option: Whisper
/// large-v3-turbo via WhisperKit, for languages Parakeet v3 doesn't cover.
///
/// The model (~1.5 GB) downloads lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the other backends.
actor WhisperKitTranscriptionEngine: TranscriptionEngine {
    /// Argmax's `large-v3-turbo`, quantized (`_632MB`). Measured with
    /// `Tools/ValidationHarness` against the full-precision
    /// `large-v3-v20240930_turbo` (~1.5 GB): byte-identical transcripts at
    /// ~40% the disk, so the same WER, and the same word timestamps and
    /// tokenizer-level vocabulary prompt tokens.
    static let modelVariant = "large-v3-v20240930_turbo_632MB"

    private var loadGeneration = LoadGeneration()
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

    #if DEBUG
        var backendIdentity: ObjectIdentifier? {
            pipe.map(ObjectIdentifier.init)
        }
    #endif

    var isReady: Bool {
        pipe != nil
    }

    /// Fetches the model files (a network round trip even when they are
    /// already on disk) and returns their folder.
    typealias Downloader = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> URL
    typealias Loader = @Sendable (_ modelFolder: URL) async throws -> WhisperKit

    private let download: Downloader
    private let load: Loader
    typealias TokenizerPreparer = @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    private let prepareTokenizer: TokenizerPreparer
    private let modelsDirectory: URL

    init(
        modelsDirectory: URL = WhisperKitTranscriptionEngine.modelDirectory,
        download: Downloader? = nil,
        load: Loader? = nil,
        prepareTokenizer: TokenizerPreparer? = nil,
        legacyTokenizerDirectory: URL? = WhisperTokenizerStorage.legacyDirectory(home: FileManager.default.homeDirectoryForCurrentUser)
    ) {
        self.modelsDirectory = modelsDirectory
        let tokenizer = WhisperTokenizerStorage(modelsDirectory: modelsDirectory)
        self.prepareTokenizer = prepareTokenizer ?? { progress in
            try await tokenizer.prepare(legacyDirectory: legacyTokenizerDirectory, progress: progress)
        }
        self.download = download ?? { progress in
            try await Self.downloadModel(
                modelsDirectory: modelsDirectory, legacyTokenizerDirectory: legacyTokenizerDirectory, progress: progress
            )
        }
        self.load = load ?? { folder in
            try await Self.loadModel(from: folder, tokenizerFolder: tokenizer.downloadBase)
        }
    }

    /// Loads the model from disk whenever a complete copy is there — the folder
    /// this process resolved earlier, or the one an earlier launch downloaded —
    /// so Whisper starts without a network. A failure to load that copy is
    /// rethrown as is: downloading would not replace files the Hub client
    /// considers current. Downloads only when no complete copy exists.
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard pipe == nil else { return }
        let token = try loadGeneration.begin()
        Log.asr.info("Loading Whisper large-v3-turbo model")
        if let localFolder = localModelFolder() {
            resolvedModelFolder = localFolder
            try await prepareTokenizerDownload(progress: progress)
            try loadGeneration.check(token)
            let candidate = try await load(localFolder)
            do {
                try loadGeneration.check(token)
            } catch {
                await candidate.unloadModels()
                throw error
            }
            pipe = candidate
            return
        }
        try Task.checkCancellation()
        let modelFolder: URL
        do {
            modelFolder = try await download(progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw ModelDownloadFailed(underlying: error)
        }
        try loadGeneration.check(token)
        resolvedModelFolder = modelFolder
        try await prepareTokenizerDownload(progress: { _ in })
        try loadGeneration.check(token)
        let candidate = try await load(modelFolder)
        do {
            try loadGeneration.check(token)
        } catch {
            await candidate.unloadModels()
            throw error
        }
        pipe = candidate
    }

    private func prepareTokenizerDownload(progress: @escaping @Sendable (Double) -> Void) async throws {
        do {
            try await prepareTokenizer(progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw ModelDownloadFailed(underlying: error)
        }
    }

    private func localModelFolder() -> URL? {
        if let resolvedModelFolder, WhisperModelFolder.isComplete(resolvedModelFolder) {
            return resolvedModelFolder
        }
        return WhisperModelFolder.existing(variant: Self.modelVariant, downloadBase: modelsDirectory)
    }

    nonisolated static func downloadModel(
        modelsDirectory: URL,
        legacyTokenizerDirectory: URL?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let folder = try await WhisperKit.download(variant: modelVariant, downloadBase: modelsDirectory) { downloadProgress in
            progress(downloadProgress.fractionCompleted * 0.95)
        }
        try await WhisperTokenizerStorage(modelsDirectory: modelsDirectory).prepare(legacyDirectory: legacyTokenizerDirectory) {
            progress(0.95 + $0 * 0.05)
        }
        return folder
    }

    nonisolated static func loadModel(from modelFolder: URL, tokenizerFolder: URL) async throws -> WhisperKit {
        try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: tokenizerFolder,
            verbose: false,
            logLevel: .none,
            download: false
        ))
    }

    /// `terms` is **not applied** to Whisper: `DecodingOptions.promptTokens`
    /// is WhisperKit's decode-time vocabulary hint, but it is not safe to use
    /// yet. A non-empty prompt can make `pipe.transcribe` return an empty
    /// transcript with no error (upstream `argmax-oss-swift#372`), and an
    /// empty transcript makes `DictationCoordinator` skip insertion, silently
    /// losing the dictation. WhisperKit 1.1.0 fixed that for plain decoding,
    /// but `Tools/ValidationHarness`'s `whisper-prompt-matrix` still finds
    /// two failures on the pinned version:
    /// with word timestamps on (confidence highlighting) short utterances come
    /// back empty again, and short or off-language term lists corrupt Dutch and
    /// German output (merged and repeated words). Re-enable only when that
    /// matrix is clean with and without `--word-timestamps`, then flip
    /// `TranscriptionEngineKind.supports(.vocabulary)` for `.whisper` too.
    /// Parakeet and Nemotron boost through CTC rescoring and Apple Speech
    /// through `contextualStrings`; neither is affected.
    ///
    /// `includeWordConfidence` sets `DecodingOptions.wordTimestamps` — off
    /// by default, since it's an extra decode step (measured small) this
    /// engine otherwise never needs. When on, each `WordTiming` becomes one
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
        // failure mode — not needed by the other engines' TDT architecture,
        // so this stays local to this engine rather than joining the shared
        // enhancement pipeline.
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
        tokenizerHasFiles || weightsOnDisk(knownDirectory: nil)
    }

    /// Checks every target `removeDownload` deletes: the tokenizer directory
    /// (which can be the only leftover after a partial removal) and the weights
    /// folder, including the directory `ModelManager` persisted across launches.
    func hasModelFilesOnDisk(knownDirectory: URL?) async -> Bool {
        tokenizerHasFiles || weightsOnDisk(knownDirectory: knownDirectory)
    }

    private var tokenizerHasFiles: Bool {
        WhisperTokenizerStorage(modelsDirectory: modelsDirectory).hasFiles
    }

    private func weightsOnDisk(knownDirectory: URL?) -> Bool {
        guard let folder = modelFolderToRemove(knownDirectory: knownDirectory) else { return false }
        return FileManager.default.fileExists(atPath: folder.path)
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
        loadGeneration.invalidate()
        let abandoned = pipe
        pipe = nil
        await abandoned?.unloadModels()
    }

    /// Deletes the downloaded model's files and resets in-memory state so
    /// `isReady` becomes false again. `resolvedModelFolder` (this process)
    /// takes priority, then `knownDirectory` (persisted from a prior
    /// process), then the variant folder an earlier launch left in WhisperKit's
    /// repo layout under the Models directory. No-ops if none exists, so it
    /// never deletes a path that isn't this model's.
    func removeDownload(knownDirectory: URL?) async throws {
        loadGeneration.invalidate()
        pipe = nil
        try WhisperTokenizerStorage(modelsDirectory: modelsDirectory).remove()
        guard let directory = modelFolderToRemove(knownDirectory: knownDirectory) else { return }
        resolvedModelFolder = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
