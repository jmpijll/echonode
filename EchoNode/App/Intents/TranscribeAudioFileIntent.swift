import AppIntents
import Foundation

/// Transcribes an existing audio file from outside the app, reusing
/// the exact same `FileTranscriptionCoordinator` the menu bar's
/// "Transcribe Audio File…" action already uses: same engines, same sibling
/// `.txt` file, same History entry. Returns the transcript text directly so
/// a Shortcuts automation can chain it into further steps, instead of
/// needing to separately locate and re-read the sibling file.
struct TranscribeAudioFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Transcribe Audio File"
    static let description = IntentDescription(
        "Transcribes an audio file with EchoNode's on-device Speech Engine and returns the text."
    )
    static var supportedModes: IntentModes {
        .background
    }

    @Parameter(title: "Audio File")
    var file: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let dependencies = AppDependencies.shared else {
            throw EchoNodeIntentError.appNotReady
        }
        let fileURL = try Self.resolvedFileURL(for: file)
        defer { Self.cleanUpIfTemporary(fileURL, original: file) }

        // A temporary copy has no meaningful sibling location, so the
        // sidecar is only written next to a file the user actually has.
        let outcome = await dependencies.fileTranscription.transcribeFile(at: fileURL, writeSidecar: file.fileURL != nil)
        switch outcome {
        case let .completed(_, _, text):
            return .result(value: text)
        case .busy:
            throw EchoNodeIntentError.busy
        case .restartingToUpdate:
            throw EchoNodeIntentError.restartingToUpdate
        case .modelPreparing:
            throw EchoNodeIntentError.modelPreparing
        case .cancelled:
            throw CancellationError()
        case let .failed(message):
            throw EchoNodeIntentError.transcriptionFailed(message)
        }
    }

    /// `IntentFile.fileURL` is `nil` when Shortcuts hands over in-memory
    /// `Data` rather than a real on-disk file (e.g. AirDrop, a generated
    /// recording) — `AudioFileDecoder.decode(fileURL:)` needs a real file,
    /// so that case is written to a temp location first, keeping the
    /// original filename's extension so format detection still works.
    static func resolvedFileURL(for file: IntentFile) throws -> URL {
        if let fileURL = file.fileURL {
            return fileURL
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension((file.filename as NSString).pathExtension)
        try file.data.write(to: tempURL)
        return tempURL
    }

    /// Only the temp file this method itself created — never the user's own
    /// original file — matching `resolvedFileURL`'s exact temp-directory
    /// naming so this can't accidentally delete anything real.
    static func cleanUpIfTemporary(_ url: URL, original file: IntentFile) {
        guard file.fileURL == nil, url.deletingLastPathComponent() == FileManager.default.temporaryDirectory else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }
}
