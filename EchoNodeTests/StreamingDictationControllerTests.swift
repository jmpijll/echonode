@testable import EchoNode
import Foundation
import Testing

/// A streaming engine that, like Nemotron after a relaunch, cannot begin a
/// session until `prepare` has loaded it, and records every call.
private actor FakeStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private(set) var events: [String] = []
    private var loaded = false
    private let failPrepare: Bool
    private let failBegin: Bool

    init(failPrepare: Bool = false, failBegin: Bool = false) {
        self.failPrepare = failPrepare
        self.failBegin = failBegin
    }

    var isReady: Bool {
        loaded
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        events.append("prepare")
        try await Task.sleep(for: .milliseconds(30))
        if failPrepare {
            throw TranscriptionError.notReady
        }
        loaded = true
        progress(1)
    }

    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        events.append("begin")
        guard loaded, !failBegin else { throw TranscriptionError.notReady }
    }

    func appendSamples(_ samples: [Float]) async throws {
        events.append("append")
    }

    func finishSession() async throws -> Transcript {
        events.append("finish")
        return Transcript(text: "done")
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

private actor StubEngine: TranscriptionEngine {
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

@MainActor
struct StreamingDictationControllerTests {
    /// The restored-model scenario: the persisted flag says the model was
    /// downloaded in an earlier run, so `ModelManager` reports it ready
    /// without this process having loaded anything.
    private func makeController(nemotron: FakeStreamingEngine) -> (StreamingDictationController, ModelManager) {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults)
        settings.setModelReady(true, for: .nemotronStreaming)
        let manager = ModelManager(
            settings: settings, parakeet: StubEngine(), parakeetUltra: StubEngine(), whisper: StubEngine(),
            nemotronStreaming: nemotron, appleSpeech: StubEngine()
        )
        let controller = StreamingDictationController(
            engines: [.nemotronStreaming: nemotron], appState: AppState(),
            prepare: { await manager.prepare($0) }
        )
        return (controller, manager)
    }

    private func begin(_ controller: StreamingDictationController) async throws {
        _ = try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
    }

    @Test func restoredEngineIsPreparedExactlyOnceBeforeTheSessionBegins() async throws {
        let engine = FakeStreamingEngine()
        let (controller, manager) = makeController(nemotron: engine)
        #expect(manager.status[.nemotronStreaming] == .ready)

        try await begin(controller)

        #expect(await engine.events == ["prepare", "begin"])
    }

    @Test func aSecondDictationDoesNotPrepareAgain() async throws {
        let engine = FakeStreamingEngine()
        let (controller, _) = makeController(nemotron: engine)

        try await begin(controller)
        _ = try await controller.finish()
        try await begin(controller)

        #expect(await engine.events == ["prepare", "begin", "finish", "begin"])
    }

    @Test func aPrepareAlreadyInFlightIsJoinedNotRepeated() async throws {
        let engine = FakeStreamingEngine()
        let (controller, manager) = makeController(nemotron: engine)

        async let warmUp = manager.prepare(.nemotronStreaming)
        try await begin(controller)
        _ = await warmUp

        #expect(await engine.events == ["prepare", "begin"])
    }

    @Test func aFailedPrepareFailsBeforeAnySessionStarts() async {
        let engine = FakeStreamingEngine(failPrepare: true)
        let (controller, _) = makeController(nemotron: engine)

        await #expect(throws: TranscriptionError.self) { try await begin(controller) }

        #expect(await engine.events == ["prepare"])
        await #expect(throws: TranscriptionError.self) { _ = try await controller.finish() }
    }

    @Test func aFailedBeginLeavesNoActiveSession() async {
        let engine = FakeStreamingEngine(failBegin: true)
        let (controller, _) = makeController(nemotron: engine)

        await #expect(throws: TranscriptionError.self) { try await begin(controller) }
        await controller.abort()

        #expect(await engine.events == ["prepare", "begin"])
    }

    @Test func abortClosesTheActiveSessionOnce() async throws {
        let engine = FakeStreamingEngine()
        let (controller, _) = makeController(nemotron: engine)
        let onSamples = try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming
        )
        onSamples([0.1, 0.2])

        await controller.abort()
        await controller.abort()

        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
        #expect(events.last == "finish")
    }
}
