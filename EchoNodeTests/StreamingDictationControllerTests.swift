@testable import EchoNode
import Foundation
import Testing

/// A chunk that the fake engine refuses, standing in for an SDK that stopped
/// accepting audio mid-session.
private struct FakeChunkError: Error {}

/// A streaming engine that, like Nemotron after a relaunch, cannot begin a
/// session until `prepare` has loaded it, and records every call.
private actor FakeStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private(set) var events: [String] = []
    private(set) var capturedSamples: [[Float]] = []
    private var loaded = false
    private let failPrepare: Bool
    private let failBegin: Bool
    private let appendGate: AttemptGate?
    private let failingAppendCall: Int?
    private var appendCalls = 0

    init(failPrepare: Bool = false, failBegin: Bool = false, appendGate: AttemptGate? = nil, failingAppendCall: Int? = nil) {
        self.failPrepare = failPrepare
        self.failBegin = failBegin
        self.appendGate = appendGate
        self.failingAppendCall = failingAppendCall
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
        appendCalls += 1
        capturedSamples.append(samples)
        if appendCalls == failingAppendCall {
            throw FakeChunkError()
        }
        await appendGate?.wait()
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

    @Test func samplesCapturedBeforeAndAfterPreparationReachTheEngineInOrder() async throws {
        let engine = FakeStreamingEngine()
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        continuation.yield([1, 2])
        continuation.yield([3])
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([4, 5])
        continuation.finish()
        _ = try await controller.finish()
        #expect(await engine.capturedSamples == [[1, 2], [3], [4, 5]])
    }

    @Test func aRecordingStoppedBeforePreparationStillReplaysItsAudio() async throws {
        let engine = FakeStreamingEngine()
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        continuation.yield([0.1, 0.2])
        continuation.finish()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        _ = try await controller.finish()
        #expect(await engine.capturedSamples == [[0.1, 0.2]])
    }

    @Test func capturedBuffersBeforePreparationAreReplayedWithoutGaps() async throws {
        let rig = try CaptureRig(ranking: [.systemDefault], connected: [.testBuiltIn])
        let engine = FakeStreamingEngine()
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try rig.service.start(onSamples: { continuation.yield($0) })
        let tap = try #require(rig.live)
        try tap.hear(0.2, count: 1600)
        try tap.hear(0.3, count: 1600)
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        try tap.hear(0.4, count: 1600)
        let recording = rig.service.stop()
        continuation.finish()
        _ = try await controller.finish()
        #expect(await engine.capturedSamples.flatMap(\.self) == recording)
    }

    @Test func abortDiscardsQueuedAudioInsteadOfTranscribingIt() async throws {
        let gate = AttemptGate()
        let engine = FakeStreamingEngine(appendGate: gate)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        continuation.yield([1])
        continuation.yield([2])
        continuation.yield([3])
        continuation.finish()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        while !gate.isWaiting {
            await Task.yield()
        }
        var abortTask: Task<Void, Never>?
        await withCheckedContinuation { started in
            abortTask = Task { @MainActor in
                started.resume()
                await controller.abort()
            }
        }
        gate.release()
        await abortTask?.value
        #expect(await engine.capturedSamples == [[1]])
        #expect(await engine.events.last == "finish")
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

    @Test func aChunkErrorFailsFinishAndStopsFeedingLaterChunks() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 2)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([1])
        continuation.yield([2])
        continuation.yield([3])
        continuation.finish()

        await #expect(throws: FakeChunkError.self) { _ = try await controller.finish() }

        #expect(await engine.capturedSamples == [[1], [2]])
        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
        #expect(!EngineSessionGate.shared(for: engine).isInUse)
    }

    @Test func aFailedStreamReleasesTheSessionGateForTheNextRecording() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 1)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([1])
        continuation.finish()
        _ = try? await controller.finish()

        try #require(!EngineSessionGate.shared(for: engine).isInUse)

        let onSamples = try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming
        )
        onSamples([2])
        let transcript = try await controller.finish()
        #expect(transcript.text == "done")
    }

    @Test func abortAfterAChunkErrorStillClosesTheSessionAndReleasesTheGate() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 1)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([1])
        continuation.yield([2])
        while await engine.capturedSamples.isEmpty {
            await Task.yield()
        }

        await controller.abort()

        #expect(await engine.capturedSamples == [[1]])
        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
        #expect(!EngineSessionGate.shared(for: engine).isInUse)
    }

    @Test func cancelAfterAChunkErrorStillClosesTheSession() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 1)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([1])
        continuation.yield([2])
        while await engine.capturedSamples.isEmpty {
            await Task.yield()
        }

        controller.cancel()
        await #expect(throws: TranscriptionError.self) { _ = try await controller.finish() }

        let gate = EngineSessionGate.shared(for: engine)
        for _ in 0 ..< 1000 where gate.isInUse {
            await Task.yield()
        }
        #expect(!gate.isInUse)
        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
    }
}
