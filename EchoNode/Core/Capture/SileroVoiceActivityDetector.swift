import FluidAudio
import Foundation

/// Silero VAD backed by FluidAudio's CoreML port.
///
/// The model (~2 MB) is fetched once on first use into
/// `~/Library/Application Support/EchoNode/Models` — the same root M3's model
/// manager will use. Loading happens lazily on the first dictation so app
/// launch never blocks, and never in unit tests or CI (which construct fakes
/// behind `VoiceActivityDetecting` instead).
actor SileroVoiceActivityDetector: VoiceActivityDetecting {
    private var manager: VadManager?
    /// A second instance, loaded separately (M20) — `VadManager`'s speech
    /// threshold is fixed at construction (`VadConfig`, not adjustable per
    /// call), so whisper mode needs its own manager rather than a config
    /// value swapped into the existing one. The underlying model is the
    /// same tiny (~2 MB) Silero checkpoint already on disk, so holding a
    /// second loaded copy is cheap and only happens for someone who
    /// actually turns whisper mode on.
    private var whisperManager: VadManager?

    /// Empirically tuned (M20) against a real whispered recording — the
    /// app's normal 0.85 threshold detected zero speech in it (raw model
    /// confidence peaked at 0.795, never crossing 0.85), while a sweep from
    /// 0.85 down to 0.2 found 0.3 was the first value that recovered the
    /// *entire* utterance as one clean segment (0.4–0.6 only caught
    /// fragments, dropping the first word or two). 0.2 worked identically
    /// to 0.3; 0.3 was kept for a small safety margin. See
    /// `docs/RESEARCH.md`'s M20 entry for the full sweep. Not yet
    /// cross-validated against a second voice/room/microphone — treat as a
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

    private func loadedManager() async throws -> VadManager {
        if let manager {
            return manager
        }
        Log.audio.info("Loading Silero VAD model")
        // VadManager appends "Models" itself, so the app-support root is passed as-is.
        let manager = try await VadManager(modelDirectory: ModelStorage.appSupportDirectory)
        self.manager = manager
        return manager
    }

    private func loadedWhisperManager() async throws -> VadManager {
        if let whisperManager {
            return whisperManager
        }
        Log.audio.info("Loading Silero VAD model (whisper-sensitivity instance)")
        let manager = try await VadManager(
            config: VadConfig(defaultThreshold: Self.whisperModeThreshold),
            modelDirectory: ModelStorage.appSupportDirectory
        )
        whisperManager = manager
        return manager
    }
}
