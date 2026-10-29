import FluidAudio
import Foundation

/// Experimental live Nemotron Unified 0.6B, 70_7_7 / 1.12 s.
/// ModelManager owns preparation; EngineSessionGate owns sessions across callers.
actor NemotronStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    typealias BackendLoader = @Sendable (NemotronUnifiedLanguage, @escaping @Sendable (Double) -> Void) async throws
        -> StreamingUnifiedAsrManager
    typealias VocabularyProvider = @Sendable ([VocabularyBoostTerm]) async -> (CustomVocabularyContext, CtcModels)?
    private let vocabulary: VocabularyProvider
    private var vocabularyConfigured = false
    private var vocabularyApplied = false
    private let loadBackend: BackendLoader?
    private let cachedModelsDirectory: URL?
    private let modelsRoot: URL
    private var loadGeneration = LoadGeneration()
    private var manager: StreamingUnifiedAsrManager?
    private var managerLanguage = NemotronUnifiedLanguage.auto
    private var appendedSampleCount = 0

    init(
        cachedModelsDirectory: URL? = nil, modelsRoot: URL? = nil, loadBackend: BackendLoader? = nil,
        vocabulary: @escaping VocabularyProvider = { _ in nil }
    ) {
        self.vocabulary = vocabulary
        self.loadBackend = loadBackend
        self.cachedModelsDirectory = cachedModelsDirectory
        self.modelsRoot = modelsRoot ?? ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    #if DEBUG
        var backendIdentity: ObjectIdentifier? {
            manager.map(ObjectIdentifier.init)
        }
    #endif

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard manager == nil else { return }
        try await load(language: .auto, progress: progress)
    }

    private func load(language: NemotronUnifiedLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        let token = try loadGeneration.begin()
        let candidate = if let loadBackend {
            try await loadBackend(language, progress)
        } else {
            try await NemotronUnified.load(
                language: language, directory: actualModelDirectory,
                localOnly: cachedModelsDirectory != nil, progress: progress
            )
        }
        do {
            try loadGeneration.check(token)
        } catch {
            await candidate.cleanup()
            throw error
        }
        let previous = manager
        manager = candidate
        managerLanguage = language
        vocabularyConfigured = false
        // Publication and migration are synchronous after the fence. A failed,
        // cancelled or superseded load must never delete the old download.
        if cachedModelsDirectory == nil, loadBackend == nil {
            do {
                try NemotronModelMigration.removeLegacy(in: modelsRoot, newModelReady: true)
            } catch {
                Log.asr.error("Could not remove legacy Nemotron download: \(error.localizedDescription, privacy: .public)")
            }
        }
        await previous?.cleanup()
    }

    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm] = [], includeWordConfidence: Bool = false) async throws {
        guard manager != nil else { throw TranscriptionError.notReady }
        let prompt = NemotronUnified.language(language.isoCode)
        // One resident manager. Prompts share files, but are immutable in the SDK.
        if prompt != managerLanguage || vocabularyConfigured {
            try await load(language: prompt, progress: { _ in })
        }
        try Task.checkCancellation()
        guard let manager else { throw TranscriptionError.notReady }
        try await NemotronUnified.reset(manager, language: managerLanguage)
        vocabularyApplied = false
        appendedSampleCount = 0
        if !terms.isEmpty, let (context, models) = await vocabulary(terms) {
            do {
                try await manager.configureVocabularyBoosting(
                    vocabulary: context, ctcModels: models,
                    config: VocabularyRescorer.Config(spotterRescueEnabled: false)
                )
                vocabularyConfigured = true
                vocabularyApplied = true
            } catch {
                // FluidAudio 0.18.0 hardcodes its default CTC tokenizer path.
                // EchoNode's existing post-hoc rescorer uses our explicit path.
                Log.asr
                    .info("Streaming vocabulary unavailable; using app-path CTC rescoring: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Auto retains its measured primer; returned timings are rebased to
        // the real audio clock for CTC fallback and Meeting Notes.
    }

    func appendSamples(_ samples: [Float]) async throws {
        guard let manager else { throw TranscriptionError.notReady }
        appendedSampleCount += samples.count
        try await NemotronUnified.append(samples, to: manager)
    }

    func finishSession() async throws -> Transcript {
        guard let manager else { throw TranscriptionError.notReady }
        let text = try await manager.finish()
        let timings = await NemotronUnified.audioTimings(manager.consumeTokenTimings(), language: managerLanguage)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, appendedSampleCount >= 16000 {
            let seconds = Double(appendedSampleCount) / 16000
            Log.asr.warning("Nemotron returned empty text after \(seconds, privacy: .public)s of audio")
        }
        return Transcript(
            text: text,
            detectedLanguageCode: NemotronUnified.detectedLanguage(text),
            tokenTimings: timings,
            vocabularyApplied: vocabularyApplied
        )
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        await manager?.setPartialTranscriptCallback(callback)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        try await appendSamples(samples)
        return try await finishSession()
    }

    var modelDirectory: URL? {
        actualModelDirectory
    }

    var hasModelFilesOnDisk: Bool {
        FileManager.default.fileExists(atPath: actualModelDirectory.path)
    }

    func unload() async {
        loadGeneration.invalidate()
        let abandoned = manager
        manager = nil
        await abandoned?.cleanup()
    }

    func removeDownload(knownDirectory _: URL?) async throws {
        await unload()
        if FileManager.default.fileExists(atPath: actualModelDirectory.path) {
            try FileManager.default.removeItem(at: actualModelDirectory)
        }
    }

    private var actualModelDirectory: URL {
        cachedModelsDirectory ?? modelsRoot.appendingPathComponent(Repo.nemotronUnified.folderName)
    }
}
