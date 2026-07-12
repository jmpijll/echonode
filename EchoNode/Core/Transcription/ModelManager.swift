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
        .whisper: .notDownloaded
    ]

    private let settings: SettingsStore
    private let engines: [TranscriptionEngineKind: any TranscriptionEngine]

    init(settings: SettingsStore, parakeet: any TranscriptionEngine, whisper: any TranscriptionEngine) {
        self.settings = settings
        engines = [.parakeet: parakeet, .whisper: whisper]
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
        guard let engine = engines[kind] else { return false }
        if await engine.isReady {
            status[kind] = .ready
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
            return true
        } catch {
            Log.asr.error("Failed to prepare \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            status[kind] = .failed(String(localized: "Download failed — check your internet connection and try again."))
            return false
        }
    }

    /// Prepares `kind` if needed, then transcribes. Throws `TranscriptionError.notReady`
    /// only if preparation itself fails after this call already reported it via `status`.
    func transcribe(_ samples: [Float], language: DictationLanguage, using kind: TranscriptionEngineKind) async throws -> Transcript {
        guard await prepare(kind), let engine = engines[kind] else { throw TranscriptionError.notReady }
        return try await engine.transcribe(samples, language: language)
    }
}
