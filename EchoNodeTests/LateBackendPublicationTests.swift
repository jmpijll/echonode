@testable import EchoNode
import Foundation
import Testing

/// The review's uncooperative loader, now using the same publication fence as
/// the real engines (whose injected factories are covered separately).
private actor LatePublishingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    let firstLoad: AttemptGate
    init(firstLoad: AttemptGate) {
        self.firstLoad = firstLoad
    }

    private(set) var prepares = 0
    private(set) var lateLoadCompleted = false
    private var generation = LoadGeneration()
    private var backend: Int?
    private var sessions: [Int: String] = [:]
    var isReady: Bool {
        backend != nil
    }

    var modelDirectory: URL? {
        nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        let token = try generation.begin()
        prepares += 1
        let id = prepares
        defer {
            if id == 1 {
                lateLoadCompleted = true
            }
        }
        if id == 1 {
            await firstLoad.wait()
        }
        try generation.check(token)
        backend = id
    }

    func removeDownload(knownDirectory: URL?) async throws {}
    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        guard let backend else { throw TranscriptionError.notReady }
        sessions[backend] = "new dictation"
    }

    func appendSamples(_ samples: [Float]) async throws {}
    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
    func finishSession() async throws -> Transcript {
        Transcript(text: backend.flatMap { sessions.removeValue(forKey: $0) } ?? "no session")
    }

    func transcribe(
        _ samples: [Float],
        language: DictationLanguage,
        terms: [VocabularyBoostTerm],
        includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        return try await finishSession()
    }
}

@MainActor struct LateBackendPublicationTests {
    @Test func lateCancelledLoadMustNotReplaceTheActiveSessionBackend() async throws {
        let suite = "LateBackendPublication.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = AttemptGate()
        let engine = LatePublishingEngine(firstLoad: gate)
        let models = ModelManager(
            settings: SettingsStore(defaults: defaults),
            parakeet: engine,
            parakeetUltra: engine,
            whisper: engine,
            nemotronStreaming: engine,
            appleSpeech: engine
        )
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState()) {
            await models.prepare($0)
        }
        let first = Task { await models.prepare(.nemotronStreaming) }
        while !gate.isWaiting {
            await Task.yield()
        }
        first.cancel()
        #expect(await first.value == false)
        #expect(await models.prepare(.nemotronStreaming))
        _ = try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming)
        gate.release()
        while await !(engine.lateLoadCompleted) {
            await Task.yield()
        }
        let transcript = try await controller.finish()
        #expect(transcript.text == "new dictation")
    }
}
