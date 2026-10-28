import Foundation
import WhisperKit

/// Override only the Whisper files for isolated checks against copied weights.
/// The tokenizer always uses the same Models-relative layout as the app and
/// never probes the legacy Documents cache.
var whisperModelsRoot: URL {
    if let path = ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"] {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return appSupportDir.appending(path: "Models", directoryHint: .isDirectory)
}

func prepareHarnessWhisperTokenizer(in modelsRoot: URL) async throws {
    let storage = WhisperTokenizerStorage(modelsDirectory: modelsRoot)
    try await storage.prepare(legacyDirectory: nil) { _ in }
    print("Tokenizer: \(storage.repositoryDirectory.path)")
}

func harnessWhisperConfiguration(modelFolder: URL, modelsRoot: URL) -> WhisperKitConfig {
    WhisperKitConfig(
        modelFolder: modelFolder.path,
        tokenizerFolder: WhisperTokenizerStorage(modelsDirectory: modelsRoot).downloadBase,
        verbose: false, logLevel: .none, download: false
    )
}
