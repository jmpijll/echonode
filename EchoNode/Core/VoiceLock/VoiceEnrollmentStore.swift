import Foundation
import Observation

/// Persists the enrolled speaker embedding (M51, "voice lock") — a 256-
/// float vector, not raw audio and not directly invertible back to speech,
/// but still a derived biometric-adjacent identifier, so it gets its own
/// file under `ModelStorage.appSupportDirectory` rather than living in
/// `SettingsStore`'s plain-plist `UserDefaults` alongside ordinary
/// preferences.
@MainActor @Observable final class VoiceEnrollmentStore {
    private(set) var embedding: [Float]?

    var isEnrolled: Bool {
        embedding != nil
    }

    private let fileURL: URL

    init(fileURL: URL = VoiceEnrollmentStore.defaultFileURL) {
        self.fileURL = fileURL
        embedding = Self.load(from: fileURL)
    }

    /// Overwrites any existing enrollment — re-enrolling is just enrolling
    /// again, no separate "update" flow.
    func save(_ embedding: [Float]) {
        self.embedding = embedding
        let data = embedding.withUnsafeBufferPointer { Data(buffer: $0) }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.asr.error("Failed to save voice-lock enrollment: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clear() {
        embedding = nil
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static func load(from url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static var defaultFileURL: URL {
        ModelStorage.appSupportDirectory
            .appending(path: "VoiceLock", directoryHint: .isDirectory)
            .appending(path: "enrollment.f32", directoryHint: .notDirectory)
    }
}
