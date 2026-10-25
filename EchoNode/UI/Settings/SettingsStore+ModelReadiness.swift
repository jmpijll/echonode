import Foundation

/// Per-engine model download/location tracking — split out of
/// `SettingsStore.swift` (M54) purely to stay under SwiftLint's
/// file-length ceiling, the same reasoning `DictationCoordinator+History.swift`/
/// `DictationCoordinator+VoiceLock.swift` already established for that type.
extension SettingsStore {
    /// Whether an engine's model has finished downloading in a previous
    /// session — an optimistic cache so the Models tab doesn't show "Not
    /// Downloaded" every launch; `prepare()` re-downloads if the files were
    /// actually removed, so a stale `true` self-heals on next use.
    func isModelReady(for engine: TranscriptionEngineKind) -> Bool {
        defaults.bool(forKey: readyKey(for: engine))
    }

    func setModelReady(_ ready: Bool, for engine: TranscriptionEngineKind) {
        defaults.set(ready, forKey: readyKey(for: engine))
    }

    private func readyKey(for engine: TranscriptionEngineKind) -> String {
        switch engine {
        case .parakeet: Keys.parakeetModelReady
        case .parakeetUltra: Keys.parakeetUltraModelReady
        case .whisper: Keys.whisperModelReady
        case .nemotronStreaming: Keys.nemotronStreamingModelReady
        case .appleSpeech: Keys.appleSpeechModelReady
        }
    }

    /// The real on-disk directory a downloaded model's files live in, if
    /// known — see `TranscriptionEngine.modelDirectory`'s doc comment for
    /// why this needs persisting at all (only WhisperKit actually depends
    /// on the stored value; Parakeet always derives its own and ignores it).
    func modelDirectory(for engine: TranscriptionEngineKind) -> URL? {
        defaults.string(forKey: directoryKey(for: engine)).map { URL(fileURLWithPath: $0) }
    }

    func setModelDirectory(_ url: URL?, for engine: TranscriptionEngineKind) {
        defaults.set(url?.path, forKey: directoryKey(for: engine))
    }

    private func directoryKey(for engine: TranscriptionEngineKind) -> String {
        switch engine {
        case .parakeet: Keys.parakeetModelDirectoryPath
        case .parakeetUltra: Keys.parakeetUltraModelDirectoryPath
        case .whisper: Keys.whisperModelDirectoryPath
        case .nemotronStreaming: Keys.nemotronStreamingModelDirectoryPath
        case .appleSpeech: Keys.appleSpeechModelDirectoryPath
        }
    }
}
