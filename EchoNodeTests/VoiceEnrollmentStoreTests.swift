@testable import EchoNode
import Foundation
import Testing

@MainActor
struct VoiceEnrollmentStoreTests {
    /// A throwaway file location so tests never touch the real enrollment
    /// file, matching `SettingsStoreTests.makeDefaults()`'s same isolation
    /// principle for `UserDefaults`.
    private func makeFileURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("voicelock-test-\(UUID().uuidString).f32")
    }

    @Test func startsWithNoEnrollment() {
        let store = VoiceEnrollmentStore(fileURL: makeFileURL())
        #expect(!store.isEnrolled)
        #expect(store.embedding == nil)
    }

    @Test func savedEmbeddingRoundTripsExactly() {
        let fileURL = makeFileURL()
        let embedding: [Float] = (0 ..< 256).map { Float($0) / 256 }

        let store = VoiceEnrollmentStore(fileURL: fileURL)
        store.save(embedding)
        #expect(store.isEnrolled)

        let reloaded = VoiceEnrollmentStore(fileURL: fileURL)
        #expect(reloaded.embedding == embedding)

        try? FileManager.default.removeItem(at: fileURL)
    }

    @Test func clearRemovesTheEnrollment() {
        let fileURL = makeFileURL()
        let store = VoiceEnrollmentStore(fileURL: fileURL)
        store.save([0.1, 0.2, 0.3])
        store.clear()
        #expect(!store.isEnrolled)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func savingTwiceOverwritesTheFirstEnrollment() {
        let fileURL = makeFileURL()
        let store = VoiceEnrollmentStore(fileURL: fileURL)
        store.save([0.1, 0.2])
        store.save([0.9, 0.8, 0.7])
        #expect(store.embedding == [0.9, 0.8, 0.7])

        try? FileManager.default.removeItem(at: fileURL)
    }
}
