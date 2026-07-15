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
    /// The real folder `WhisperKit.download` resolved and downloaded into —
    /// captured the moment it's known, since WhisperKit derives this
    /// dynamically (a HuggingFace file-listing search to disambiguate the
    /// variant path) rather than from a static formula the way Parakeet's
    /// folder name can be. Only known once `prepare()` has succeeded at
    /// least once *in this process*; `ModelManager` persists it via
    /// `modelDirectory` so `removeDownload` still has it after a relaunch
    /// that never calls `prepare()` again.
    private var resolvedModelFolder: URL?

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
        resolvedModelFolder = modelFolder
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

    /// Only known this process if `prepare()` has already succeeded once —
    /// otherwise `nil`, and `removeDownload` falls back to whatever
    /// `ModelManager` last persisted (see the protocol's doc comment).
    var modelDirectory: URL? {
        resolvedModelFolder
    }

    /// Deletes the downloaded model's files and resets in-memory state so
    /// `isReady` becomes false again. `resolvedModelFolder` (this process)
    /// takes priority; falls back to `knownDirectory` (persisted from a
    /// prior process) only when this process never resolved its own — and
    /// no-ops rather than guessing if neither is known, since a wrong path
    /// could delete something that isn't actually this model's files.
    func removeDownload(knownDirectory: URL?) async throws {
        pipe = nil
        guard let directory = resolvedModelFolder ?? knownDirectory else { return }
        resolvedModelFolder = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
