import FluidAudio
import Foundation

func latencyModelFiles() throws -> LatencyModelFiles {
    try LatencyModelFiles(
        path: ProcessInfo.processInfo.environment["ECHONODE_VALIDATION_MODELS_DIRECTORY"],
        realModelsDirectory: URL.applicationSupportDirectory.appending(path: "EchoNode/Models")
    )
}

func loadCachedLatencyNemotron() async throws -> StreamingNemotronMultilingualAsrManager {
    let files = try latencyModelFiles()
    let directory = try cachedLatencyNemotronDirectory(files)
    // Unlike downloadAndPreloadShared, this API never downloads or repairs.
    let shared = try await StreamingNemotronMultilingualAsrManager.preloadShared(from: directory)
    let manager = StreamingNemotronMultilingualAsrManager()
    try await manager.loadFromShared(shared)
    return manager
}

func cachedLatencyNemotronDirectory(_ files: LatencyModelFiles) throws -> URL {
    let relative = Repo.nemotronMultilingual.folderName + "/multilingual/1120ms"
    let directory = try files.require(relative)
    for name in ["metadata.json", "tokenizer.json"] {
        _ = try files.require(relative + "/" + name)
    }
    func hasModel(_ name: String) -> Bool {
        [".mlmodelc", ".mlpackage"].contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent(name + $0).path) }
    }
    guard hasModel("encoder"),
          ["decoder_joint_argmax", "decoder_joint_noencproj", "decoder_joint"].contains(where: hasModel)
          || (hasModel("decoder") && hasModel("joint")),
          !hasModel("joint_noencproj_batched") || (hasModel("decoder") && hasModel("joint"))
    else { throw LatencyModelFiles.Failure.missingAsset(relative + " (encoder and complete decoding path required)") }
    return directory
}
