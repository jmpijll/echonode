@testable import EchoNode
import Foundation
import Testing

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
        await gate.waitUntilWaiting()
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
        let (terminated, terminatedContinuation) = AsyncStream<Void>.makeStream()
        continuation.onTermination = { _ in terminatedContinuation.yield(()) }
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream,
            ownedContinuation: continuation
        )
        continuation.yield([1])
        continuation.yield([2])
        var terminations = terminated.makeAsyncIterator()
        // Termination proves the feed's catch block recorded its error first.
        _ = await terminations.next()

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
        let (terminated, terminatedContinuation) = AsyncStream<Void>.makeStream()
        continuation.onTermination = { _ in terminatedContinuation.yield(()) }
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream,
            ownedContinuation: continuation
        )
        continuation.yield([1])
        continuation.yield([2])
        var terminations = terminated.makeAsyncIterator()
        // Termination proves the feed's catch block recorded its error first.
        _ = await terminations.next()

        await controller.cancel()?.value
        await #expect(throws: TranscriptionError.self) { _ = try await controller.finish() }

        #expect(!EngineSessionGate.shared(for: engine).isInUse)
        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
    }

    @Test func anEngineCancellationErrorDuringFeedFailsFinish() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 1, failAppendWithCancellation: true)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream
        )
        continuation.yield([1])
        continuation.finish()

        // The feed itself was never cancelled, so this is a real engine failure
        // and must not pass as a complete transcript.
        await #expect(throws: CancellationError.self) { _ = try await controller.finish() }

        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
        #expect(!EngineSessionGate.shared(for: engine).isInUse)
    }

    @Test func aFeedFailureFinishesTheCallersInputStream() async throws {
        let engine = FakeStreamingEngine(failingAppendCall: 1)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        let (terminated, terminatedContinuation) = AsyncStream<Void>.makeStream()
        continuation.onTermination = { _ in terminatedContinuation.yield(()) }
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream,
            ownedContinuation: continuation
        )
        continuation.yield([1])

        var terminations = terminated.makeAsyncIterator()
        _ = await terminations.next()

        let result = continuation.yield([2])
        let isTerminated = switch result {
        case .terminated: true
        default: false
        }
        #expect(isTerminated)
        await controller.abort()
    }

    @Test func callerCancellationWhileFinishingStillClosesTheSession() async throws {
        let appendGate = AttemptGate()
        let finishGate = AttemptGate()
        let engine = FakeStreamingEngine(appendGate: appendGate, finishGate: finishGate)
        let (controller, _) = makeController(nemotron: engine)
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        try await controller.begin(
            language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming, input: stream,
            ownedContinuation: continuation
        )
        continuation.yield([1])
        await appendGate.waitUntilWaiting()

        let finishing = Task { try await controller.finish() }
        appendGate.release()
        // finish() drains the feed before entering the engine's finishSession.
        await finishGate.waitUntilWaiting()
        finishing.cancel()
        finishGate.release()

        // Cancelling the caller must not abandon the session half-closed.
        let transcript = try await finishing.value
        #expect(transcript.text == "done")
        #expect(!EngineSessionGate.shared(for: engine).isInUse)
        let events = await engine.events
        #expect(events.filter { $0 == "finish" }.count == 1)
    }
}
