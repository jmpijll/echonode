import Foundation

/// Where every downloaded ML model (VAD, ASR) lives — never bundled, never
/// committed (`AGENTS.md`), and shared by every FluidAudio/WhisperKit backend
/// so a user only has one folder to check disk usage or clear.
nonisolated enum ModelStorage {
    /// `~/Library/Application Support/EchoNode`.
    static var appSupportDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "EchoNode", directoryHint: .isDirectory)
    }
}
