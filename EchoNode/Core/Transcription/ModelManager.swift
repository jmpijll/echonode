import Observation

/// Download/readiness state of one engine's model, for the Models settings UI.
nonisolated enum ModelStatus: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case failed(String)
}

/// Owns both transcription engines and their download lifecycle, so
/// `DictationCoordinator` and the Models settings tab share one source of
/// truth for "is this engine ready to transcribe".
@MainActor @Observable final class ModelManager {
    private(set) var status: [TranscriptionEngineKind: ModelStatus] = [
        .parakeet: .notDownloaded,
        .whisper: .notDownloaded,
        .nemotronStreaming: .notDownloaded,
        // Always ready from the start — no engine-wide download exists to
        // wait for; see AppleSpeechTranscriptionEngine's doc comment.
        .appleSpeech: .ready
    ]

    private let settings: SettingsStore
    private let engines: [TranscriptionEngineKind: any TranscriptionEngine]
    /// In-flight `prepare` per engine (M25 review fix) — a second caller
    /// while one is already running (e.g. the launch-time proactive prepare
    /// racing a Settings "Download" click, or a dictation whose per-app
    /// override resolves to a not-yet-ready engine) now joins the existing
    /// download instead of starting a second concurrent `engine.prepare()`
    /// on the same actor, which could interleave two downloads of the same
    /// files. Cleared when the prepare finishes, either way.
    private var inFlightPrepares: [TranscriptionEngineKind: Task<Bool, Never>] = [:]

    init(
        settings: SettingsStore,
        parakeet: any TranscriptionEngine,
        whisper: any TranscriptionEngine,
        nemotronStreaming: any TranscriptionEngine,
        appleSpeech: any TranscriptionEngine
    ) {
        self.settings = settings
        // `.appleSpeech` maps to the *batch* engine here (file transcription
        // and any batch path); its live-dictation streaming is served by a
        // separate instance in `StreamingDictationController` (M47 merge).
        engines = [
            .parakeet: parakeet, .whisper: whisper, .nemotronStreaming: nemotronStreaming,
            .appleSpeech: appleSpeech
        ]
        for kind in TranscriptionEngineKind.allCases where settings.isModelReady(for: kind) {
            status[kind] = .ready
        }
    }

    /// Downloads and loads an engine's model if it isn't ready yet.
    ///
    /// Checks the engine's own `isReady` (in-memory) rather than the cached
    /// `status` — `status[kind]` starts as `.ready` on launch purely from
    /// the persisted "downloaded in a previous session" flag (see
    /// `SettingsStore.isModelReady`), which says nothing about whether
    /// *this* process has actually loaded the model yet. Every fresh launch
    /// starts with a nil engine, so trusting `status` here skipped loading
    /// entirely and every transcription failed with `.notReady`.
    @discardableResult
    func prepare(_ kind: TranscriptionEngineKind) async -> Bool {
        if let inFlight = inFlightPrepares[kind] {
            return await inFlight.value
        }
        let task = Task { await runPrepare(kind) }
        inFlightPrepares[kind] = task
        let result = await task.value
        inFlightPrepares[kind] = nil
        return result
    }

    /// The actual prepare body — only ever running once per engine at a
    /// time, via `prepare`'s in-flight dedup above.
    private func runPrepare(_ kind: TranscriptionEngineKind) async -> Bool {
        guard let engine = engines[kind] else { return false }
        if await engine.isReady {
            status[kind] = .ready
            await persistModelDirectory(for: kind, engine: engine)
            return true
        }
        status[kind] = .downloading(progress: 0)
        do {
            try await engine.prepare { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.status[kind] = .downloading(progress: progress)
                }
            }
            status[kind] = .ready
            settings.setModelReady(true, for: kind)
            await persistModelDirectory(for: kind, engine: engine)
            return true
        } catch {
            Log.asr.error("Failed to prepare \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            status[kind] = .failed(String(localized: "Download failed — check your internet connection and try again."))
            return false
        }
    }

    /// Deletes a downloaded model's files ("Remove Download", Settings →
    /// Transcription) and resets its status back to "not downloaded".
    /// Refuses while a download is actively in progress — removing files
    /// mid-download would just race the download's own writes.
    @discardableResult
    func removeDownload(_ kind: TranscriptionEngineKind) async -> Bool {
        guard let engine = engines[kind] else { return false }
        // Covers both the visible downloading state and the brief window
        // where a prepare is in flight but hasn't set `.downloading` yet.
        if case .downloading = status[kind] ?? .notDownloaded {
            return false
        }
        guard inFlightPrepares[kind] == nil else { return false }
        do {
            try await engine.removeDownload(knownDirectory: settings.modelDirectory(for: kind))
            status[kind] = .notDownloaded
            settings.setModelReady(false, for: kind)
            settings.setModelDirectory(nil, for: kind)
            return true
        } catch {
            Log.asr.error(
                "Failed to remove \(kind.rawValue, privacy: .public) model files: \(error.localizedDescription, privacy: .public)"
            )
            status[kind] = .failed(
                String(localized: "Couldn't remove the downloaded files. Try again, or delete them manually from Finder.")
            )
            return false
        }
    }

    private func persistModelDirectory(for kind: TranscriptionEngineKind, engine: any TranscriptionEngine) async {
        if let directory = await engine.modelDirectory {
            settings.setModelDirectory(directory, for: kind)
        }
    }

    /// Prepares `kind` if needed, then transcribes. Throws `TranscriptionError.notReady`
    /// only if preparation itself fails after this call already reported it via `status`.
    /// `terms` (M22) is only consumed by the Whisper engine's implementation
    /// — see `TranscriptionEngine.transcribe(_:language:terms:)`'s doc comment.
    /// `includeWordConfidence` (M34) is only consumed by Whisper/Apple
    /// Speech — see that same doc comment.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, using kind: TranscriptionEngineKind,
        terms: [VocabularyBoostTerm] = [], includeWordConfidence: Bool = false
    ) async throws -> Transcript {
        guard await prepare(kind), let engine = engines[kind] else { throw TranscriptionError.notReady }
        return try await engine.transcribe(samples, language: language, terms: terms, includeWordConfidence: includeWordConfidence)
    }
}
