import Foundation

/// Only the exact legacy repository is eligible. No parent or SDK cache purge.
nonisolated enum NemotronModelMigration {
    static let legacyFolder = "Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML"

    static func removeLegacy(in modelsRoot: URL, newModelReady: Bool) throws {
        guard newModelReady else { return }
        let legacy = modelsRoot.appendingPathComponent(legacyFolder)
        guard FileManager.default.fileExists(atPath: legacy.path) else { return }
        // Removing a symlink unlinks that entry; it never traverses its target.
        try FileManager.default.removeItem(at: legacy)
    }
}
