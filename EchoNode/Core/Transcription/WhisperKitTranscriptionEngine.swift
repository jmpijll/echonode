import Foundation
import WhisperKit

/// The multilingual transcription engine option (ADR 0002): Whisper
/// large-v3-turbo via WhisperKit, for languages Parakeet v3 doesn't cover.
///
/// The model (~1.5 GB) downloads lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the other backends.
actor WhisperKitTranscriptionEngine: TranscriptionEngine {
    /// Argmax's recommended maximum-accuracy variant for Apple platforms.
    private static let modelVariant = "large-v3-v20240930_turbo"

    private var pipe: WhisperKit?

    var isReady: Bool {
        pipe != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard pipe == nil else { return }
        Log.asr.info("Loading Whisper large-v3-turbo model")
        let modelFolder = try await WhisperKit.download(
            variant: Self.modelVariant,
            downloadBase: Self.modelDirectory
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        pipe = try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .none,
            download: false
        ))
    }

    func transcribe(_ samples: [Float], language: DictationLanguage) async throws -> Transcript {
        guard let pipe else { throw TranscriptionError.notReady }
        let options = DecodingOptions(language: language.isoCode, detectLanguage: language.isoCode == nil)
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined(separator: " ")
        // Only meaningful when auto-detecting — when a language was already
        // specified, `results.first?.language` just echoes it back.
        let detected = language.isoCode == nil ? results.first?.language : nil
        return Transcript(text: text, detectedLanguageCode: detected)
    }

    private static var modelDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }
}
