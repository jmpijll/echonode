import Foundation
import WhisperKit

/// `whisper-offline`: shows that a fresh process loads the already-downloaded
/// Whisper model from disk and transcribes with `WhisperKit.download` never
/// called — the path `WhisperKitTranscriptionEngine.prepare` takes on a Mac
/// with the model cached and no network.
///
/// It reports whether this process can reach the Hub at all, so run it with
/// networking denied to the process to make that proof airtight:
///
///     sandbox-exec -p '(version 1)(allow default)(deny network*)' \
///         .build/release/ValidationHarness whisper-offline
///
/// The folder is found by `WhisperModelFolder`, the same file the app
/// compiles (this package links it rather than copying it). Exits 1 when no
/// complete model is on disk instead of downloading one.
func runWhisperOfflineCheck(cpuOnly: Bool = false) async throws {
    let modelsRoot = whisperModelsRoot
    await print("Network probe: \(hubIsReachable() ? "Hub reachable" : "Hub unreachable")")

    guard let folder = WhisperModelFolder.existing(variant: "large-v3-v20240930_turbo_632MB", downloadBase: modelsRoot) else {
        print(
            "No complete Whisper model under \(modelsRoot.path); the app would download here. WhisperKit.download calls: 0 (not attempted)"
        )
        exit(1)
    }
    print("Found complete model folder: \(folder.path)")

    let loadStart = Date()
    let config = harnessWhisperConfiguration(modelFolder: folder, modelsRoot: modelsRoot)
    if cpuOnly {
        config.computeOptions = ModelComputeOptions(melCompute: .cpuOnly, audioEncoderCompute: .cpuOnly, textDecoderCompute: .cpuOnly)
        print("Compute: CPU only")
    }
    let pipe = try await WhisperKit(config)
    print("Loaded from disk in \(String(format: "%.1f", Date().timeIntervalSince(loadStart)))s; WhisperKit.download calls: 0")

    let samples = try synthesize(text: "Testing Whisper without any network connection.", voice: "Samantha", trailingSilenceSeconds: 0.3)
    let results = try await pipe.transcribe(audioArray: samples, decodeOptions: DecodingOptions(language: "en", detectLanguage: false))
    print("Transcript: \(results.map(\.text).joined(separator: " "))")
}

private func hubIsReachable() async -> Bool {
    var request = URLRequest(url: URL(string: "https://huggingface.co")!)
    request.httpMethod = "HEAD"
    request.timeoutInterval = 5
    return await (try? URLSession.shared.data(for: request)) != nil
}
