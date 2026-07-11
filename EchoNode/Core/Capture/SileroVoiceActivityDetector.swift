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
    /// FluidAudio appends "Models" itself, so this is the app-support root.
    static var modelsBaseDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "EchoNode", directoryHint: .isDirectory)
    }

    private var manager: VadManager?

    func speechRanges(in samples: [Float]) async throws -> [Range<Int>] {
        let manager = try await loadedManager()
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
        let manager = try await VadManager(modelDirectory: Self.modelsBaseDirectory)
        self.manager = manager
        return manager
    }
}
