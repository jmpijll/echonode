@testable import EchoNode
import Foundation
import Testing

/// A controllable `TranscriptionEngine` for exercising `ModelManager`'s
/// prepare lifecycle without any real model — the real engines can't run in
/// tests or CI (no models on disk, no network allowed).
private actor FakeEngine: TranscriptionEngine {
    private(set) var prepareCallCount = 0
    private var ready = false

    var isReady: Bool {
        ready
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        prepareCallCount += 1
        // Long enough that a second caller reliably arrives while this one
        // is still in flight — what the dedup test below depends on.
        try await Task.sleep(for: .milliseconds(50))
        ready = true
        progress(1)
    }

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {
        ready = false
    }
}

@MainActor
struct ModelManagerTests {
    /// A throwaway UserDefaults suite so tests never touch real preferences.
    private func makeManager(parakeet: FakeEngine) -> ModelManager {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return ModelManager(
            settings: SettingsStore(defaults: defaults),
            parakeet: parakeet,
            whisper: FakeEngine(),
            nemotronStreaming: FakeEngine(),
            appleSpeech: FakeEngine(),
            appleSpeechStreaming: FakeEngine()
        )
    }

    /// M25 review fix: a second `prepare` while one is already in flight
    /// must join the existing download, never start a second concurrent
    /// `engine.prepare()` for the same files.
    @Test func concurrentPreparesJoinIntoOneEnginePrepare() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)

        async let first = manager.prepare(.parakeet)
        async let second = manager.prepare(.parakeet)
        let results = await (first, second)

        #expect(results.0)
        #expect(results.1)
        #expect(await engine.prepareCallCount == 1)
        #expect(manager.status[.parakeet] == .ready)
    }

    @Test func prepareOnAnAlreadyReadyEngineDoesNotPrepareAgain() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)
        _ = await manager.prepare(.parakeet)

        let result = await manager.prepare(.parakeet)

        #expect(result)
        #expect(await engine.prepareCallCount == 1)
        #expect(manager.status[.parakeet] == .ready)
    }

    @Test func removeDownloadRefusesWhileAPrepareIsInFlight() async {
        let engine = FakeEngine()
        let manager = makeManager(parakeet: engine)

        async let preparing = manager.prepare(.parakeet)
        // Give the prepare a moment to actually be in flight.
        try? await Task.sleep(for: .milliseconds(10))
        let removed = await manager.removeDownload(.parakeet)
        _ = await preparing

        #expect(!removed)
        #expect(manager.status[.parakeet] == .ready)
    }
}
