import CoreML
import FluidAudio
import Foundation

/// Silero VAD backed by FluidAudio's CoreML port.
///
/// The model (~2 MB) is fetched once on first use into
/// `~/Library/Application Support/EchoNode/Models` — the same root the model
/// manager uses. Launch preloads the configured sensitivity after the selected
/// batch engine, when memory pressure allows; first use remains the fallback.
/// Neither path runs in unit tests or CI, which use fakes behind the protocols.
actor SileroVoiceActivityDetector: VoiceActivityDetecting, VoiceActivityPreparing {
    private let cachedModelURL: URL?

    init(cachedModelURL: URL? = nil) {
        self.cachedModelURL = cachedModelURL
    }

    private var manager: VadManager?
    private var loadingTask: Task<VadManager, Error>?
    /// A second instance, loaded separately — `VadManager`'s speech
    /// threshold is fixed at construction (`VadConfig`, not adjustable per
    /// call), so whisper mode needs its own manager rather than a config
    /// value swapped into the existing one. The underlying model is the
    /// same tiny (~2 MB) Silero checkpoint already on disk, so holding a
    /// second loaded copy is cheap and only happens for someone who
    /// actually turns whisper mode on.
    private var whisperManager: VadManager?
    private var whisperLoadingTask: Task<VadManager, Error>?

    /// Empirically tuned against a real whispered recording — the
    /// app's normal 0.85 threshold detected zero speech in it (raw model
    /// confidence peaked at 0.795, never crossing 0.85), while a sweep from
    /// 0.85 down to 0.2 found 0.3 was the first value that recovered the
    /// *entire* utterance as one clean segment (0.4–0.6 only caught
    /// fragments, dropping the first word or two). 0.2 worked identically
    /// to 0.3; 0.3 was kept for a small safety margin. See
    /// Not yet cross-validated against a second voice/room/microphone — treat as a
    /// well-evidenced starting point, not a universal constant.
    private static let whisperModeThreshold: Float = 0.3

    func speechRanges(in samples: [Float], whisperMode: Bool) async throws -> [Range<Int>] {
        let manager = whisperMode ? try await loadedWhisperManager() : try await loadedManager()
        let segments = try await manager.segmentSpeech(samples, config: .default)
        return segments.map { segment in
            segment.startSample(sampleRate: VadManager.sampleRate)
                ..< segment.endSample(sampleRate: VadManager.sampleRate)
        }
    }

    func prepare(whisperMode: Bool) async throws {
        try Task.checkCancellation()
        if whisperMode {
            _ = try await loadedWhisperManager()
        } else {
            _ = try await loadedManager()
        }
    }

    private func loadedManager() async throws -> VadManager {
        if let manager {
            return manager
        }
        Log.audio.info("Loading Silero VAD model")
        // VadManager appends "Models" itself, so the app-support root is passed as-is.
        let task = loadingTask ?? Task { try await load(config: .default) }
        loadingTask = task
        defer {
            if loadingTask == task {
                loadingTask = nil
            }
        }
        let manager = try await task.value
        try Task.checkCancellation()
        self.manager = manager
        return manager
    }

    private func loadedWhisperManager() async throws -> VadManager {
        if let whisperManager {
            return whisperManager
        }
        Log.audio.info("Loading Silero VAD model (whisper-sensitivity instance)")
        let task = whisperLoadingTask ?? Task { try await load(config: VadConfig(defaultThreshold: Self.whisperModeThreshold)) }
        whisperLoadingTask = task
        defer {
            if whisperLoadingTask == task {
                whisperLoadingTask = nil
            }
        }
        let manager = try await task.value
        try Task.checkCancellation()
        whisperManager = manager
        return manager
    }

    private func load(config: VadConfig) async throws -> VadManager {
        guard let cachedModelURL else {
            return try await VadManager(config: config, modelDirectory: ModelStorage.appSupportDirectory)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = config.computeUnits
        let model = try await MLModel.load(contentsOf: cachedModelURL, configuration: configuration)
        return VadManager(config: config, vadModel: model)
    }
}
