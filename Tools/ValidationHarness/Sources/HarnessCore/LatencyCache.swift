import FluidAudio
import Foundation

func latencyModelFiles() throws -> LatencyModelFiles {
    try LatencyModelFiles(
        path: ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"],
        realModelsDirectory: URL.applicationSupportDirectory.appending(path: "EchoNode/Models")
    )
}

func loadCachedLatencyNemotron() async throws -> UnifiedNemotronHarness {
    let files = try latencyModelFiles()
    let directory = try cachedLatencyNemotronDirectory(files)
    let engine = UnifiedNemotronHarness(directory: directory)
    try await engine.prepare("en")
    return engine
}

func cachedLatencyNemotronDirectory(_ files: LatencyModelFiles) throws -> URL {
    let relative = Repo.nemotronUnified.folderName
    let directory = try files.require(relative)
    guard NemotronUnified.isComplete(directory) else {
        throw LatencyModelFiles.Failure.missingAsset(relative + " (complete Unified 70_7_7 required)")
    }
    return directory
}
