import FluidAudio
import Foundation

/// The default transcription engine (ADR 0002): Parakeet TDT 0.6B v3 via
/// FluidAudio, running on the Neural Engine.
///
/// Models (~634 MB) download lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the Silero VAD model.
actor ParakeetTranscriptionEngine: TranscriptionEngine {
    private var manager: AsrManager?
    private var decoderState: TdtDecoderState?

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard manager == nil else { return }
        Log.asr.info("Loading Parakeet TDT v3 model")
        let models = try await AsrModels.downloadAndLoad(
            to: Self.modelDirectory,
            version: .v3
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        let manager = AsrManager(config: .default, models: models)
        self.manager = manager
        decoderState = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
    }

    func transcribe(_ samples: [Float], language: DictationLanguage) async throws -> Transcript {
        guard let manager, var state = decoderState else { throw TranscriptionError.notReady }
        let hint = language.isoCode.flatMap { Language(rawValue: $0) }
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
        decoderState = state
        return Transcript(text: result.text)
    }

    /// `AsrModels` derives the real model folder from this URL's *parent*
    /// directory (it discards the last path component and substitutes its
    /// own repo-specific folder name) — the last segment here is a
    /// placeholder so the parent lands on `ModelStorage.appSupportDirectory/Models`.
    private static var modelDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models/parakeet", directoryHint: .notDirectory)
    }
}
