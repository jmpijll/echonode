@testable import EchoNode
import Foundation
import Testing

private actor SharedPreparationEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    let prepareGate: AttemptGate?
    let beginGate: AttemptGate?
    let batchGate: AttemptGate?
    private(set) var prepareWasCancelled: Bool?
    private(set) var preparations = 0
    private var ready = false
    private(set) var begins = 0
    private(set) var finishes = 0
    private var session: Int?
    var isReady: Bool {
        prepareGate == nil || ready
    }

    var modelDirectory: URL? {
        nil
    }

    init(prepareGate: AttemptGate? = nil, beginGate: AttemptGate? = nil, batchGate: AttemptGate? = nil) {
        self.prepareGate = prepareGate
        self.beginGate = beginGate
        self.batchGate = batchGate
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        preparations += 1
        let first = preparations == 1
        if first {
            await prepareGate?.wait()
        }
        if first {
            prepareWasCancelled = Task.isCancelled
        }
        ready = true
    }

    func removeDownload(knownDirectory: URL?) async throws {}
    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        begins += 1
        session = begins
        if begins == 1 {
            await beginGate?.wait()
        }
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
    func appendSamples(_ samples: [Float]) async throws {}
    func finishSession() async throws -> Transcript {
        finishes += 1
        let text = session.map { "session\($0)" } ?? "no session"
        session = nil
        return Transcript(text: text)
    }

    func transcribe(
        _ samples: [Float],
        language: DictationLanguage,
        terms: [VocabularyBoostTerm],
        includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        await batchGate?.wait()
        return try await finishSession()
    }
}

@MainActor struct SharedModelPreparationTests {
    private func manager(_ engine: SharedPreparationEngine, _ settings: SettingsStore) -> ModelManager {
        ModelManager(
            settings: settings,
            parakeet: engine,
            parakeetUltra: engine,
            whisper: engine,
            nemotronStreaming: engine,
            appleSpeech: engine
        )
    }

    @Test func cancellationMustReachTheRealModelPreparationTask() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = AttemptGate()
        let engine = SharedPreparationEngine(prepareGate: gate)
        let manager = manager(engine, SettingsStore(defaults: defaults))
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState()) {
            await manager.prepare($0)
        }
        let begin = Task { try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming) }
        while !gate.isWaiting {
            await Task.yield()
        }
        controller.cancel()
        await #expect(throws: CancellationError.self) { try await begin.value }
        // The shared load is detached immediately, but its SDK task still owns
        // the engine until it returns, so removal stays refused.
        #expect(manager.isInUse(.nemotronStreaming))
        #expect(manager.status[.nemotronStreaming] == .notDownloaded)
        gate.release()
        while await engine.prepareWasCancelled == nil {
            await Task.yield()
        }
        #expect(await engine.prepareWasCancelled == true)
    }

    @Test func aNewPrepareCanRetryBeforeTheAbandonedSDKCallReturns() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = AttemptGate()
        let engine = SharedPreparationEngine(prepareGate: gate)
        let manager = manager(engine, SettingsStore(defaults: defaults))
        let first = Task { await manager.prepare(.nemotronStreaming) }
        while !gate.isWaiting {
            await Task.yield()
        }
        first.cancel()
        #expect(await first.value == false)
        // A retry may start before the abandoned SDK call returns; removal and
        // unload stay blocked until it does.
        #expect(manager.isInUse(.nemotronStreaming))
        #expect(manager.status[.nemotronStreaming] == .notDownloaded)
        #expect(await manager.prepare(.nemotronStreaming))
        #expect(await engine.preparations == 2)
        #expect(gate.isWaiting)
        gate.release()
        while await engine.prepareWasCancelled == nil {
            await Task.yield()
        }
        #expect(await engine.prepareWasCancelled == true)
        #expect(manager.status[.nemotronStreaming] == .ready)
    }

    @Test func deadlineWithdrawsTheRealManagerWaiterAndAllowsRetry() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = AttemptGate(), clock = ManualClock()
        let engine = SharedPreparationEngine(prepareGate: gate)
        let settings = SettingsStore(defaults: defaults)
        settings.setModelReady(true, for: .nemotronStreaming)
        let manager = manager(engine, settings)
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState(), clock: clock) {
            await manager.prepare($0)
        }
        let begin = Task { try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming) }
        while !gate.isWaiting || !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: .seconds(60))
        await #expect(throws: TranscriptionError.self) { try await begin.value }
        #expect(manager.isInUse(.nemotronStreaming), "the abandoned SDK task still owns the engine")
        #expect(manager.status[.nemotronStreaming] == .ready)
        #expect(await manager.prepare(.nemotronStreaming))
        #expect(await engine.preparations == 2)
        gate.release()
        while await engine.prepareWasCancelled == nil {
            await Task.yield()
        }
        #expect(await engine.prepareWasCancelled == true)
        #expect(manager.status[.nemotronStreaming] == .ready)
    }

    @Test func oneWaiterWithdrawingDoesNotCancelTheOtherWaiter() async {
        let preparation = ModelPreparation(previousStatus: .ready, previouslyFailedWithFiles: false)
        var withdrawals = 0
        preparation.onAbandoned = { withdrawals += 1 }
        let first = Task { await preparation.wait() }
        let second = Task { await preparation.wait() }
        while preparation.waiterCount != 2 {
            await Task.yield()
        }
        first.cancel()
        #expect(await first.value == false)
        #expect(preparation.waiterCount == 1)
        #expect(withdrawals == 0)
        preparation.finish(true)
        #expect(await second.value)
    }

    @Test func anUnattendedSharedLoadHasAnInactivityDeadlineAndCanRetry() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = AttemptGate(), clock = ManualClock()
        let engine = SharedPreparationEngine(prepareGate: gate)
        let manager = ModelManager(
            settings: SettingsStore(defaults: defaults), parakeet: engine, parakeetUltra: engine, whisper: engine,
            nemotronStreaming: engine, appleSpeech: engine, preparationPolicy: .init(clock: clock, inactivityTimeout: .seconds(10))
        )
        let load = Task { await manager.prepare(.nemotronStreaming) }
        while !gate.isWaiting || !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: .seconds(10))
        #expect(await load.value == false)
        #expect(manager.isInUse(.nemotronStreaming), "the abandoned SDK task still owns the engine")
        #expect(await manager.prepare(.nemotronStreaming))
        #expect(await engine.preparations == 2)
        gate.release()
        while await engine.prepareWasCancelled == nil {
            await Task.yield()
        }
        #expect(await engine.prepareWasCancelled == true)
        #expect(manager.status[.nemotronStreaming] == .ready)
    }

    @Test func progressRefreshesTheSharedLoadInactivityDeadline() async {
        let clock = ManualClock()
        let preparation = ModelPreparation(
            previousStatus: .ready,
            previouslyFailedWithFiles: false,
            policy: .init(clock: clock, inactivityTimeout: .seconds(10))
        )
        var abandoned = false
        preparation.onAbandoned = { abandoned = true }
        preparation.armDeadline()
        while !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: .seconds(9))
        preparation.armDeadline()
        while !clock.hasSleepers {
            await Task.yield()
        }
        clock.advance(by: .seconds(2))
        #expect(clock.hasSleepers)
        #expect(!abandoned)
        clock.advance(by: .seconds(8))
        while !abandoned {
            await Task.yield()
        }
        preparation.finish(false)
    }

    @Test func aQueuedBatchCanWithdrawWithoutEnteringTheAbandonedSession() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let beginGate = AttemptGate()
        let engine = SharedPreparationEngine(beginGate: beginGate)
        let manager = manager(engine, SettingsStore(defaults: defaults))
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState()) {
            await manager.prepare($0)
        }
        let begin = Task { try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming) }
        while !beginGate.isWaiting {
            await Task.yield()
        }
        controller.cancel()
        await #expect(throws: CancellationError.self) { try await begin.value }
        let sessions = EngineSessionGate.shared(for: engine)
        let batch = Task { try await manager.transcribe([0], language: .auto, using: .nemotronStreaming) }
        while sessions.waitingCount == 0 {
            await Task.yield()
        }
        batch.cancel()
        await #expect(throws: CancellationError.self) { try await batch.value }
        #expect(sessions.waitingCount == 0)
        #expect(await engine.begins == 1)
        beginGate.release()
        let retry = try await manager.transcribe([0], language: .auto, using: .nemotronStreaming)
        #expect(retry.text == "session2")
        #expect(!sessions.isInUse)
        #expect(await engine.finishes == 2)
    }

    @Test func lateStreamingCleanupMustNotCloseANewBatchSession() async throws {
        let suite = "SharedModelPreparation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let beginGate = AttemptGate(), batchGate = AttemptGate()
        let engine = SharedPreparationEngine(beginGate: beginGate, batchGate: batchGate)
        let manager = manager(engine, SettingsStore(defaults: defaults))
        let controller = StreamingDictationController(engines: [.nemotronStreaming: engine], appState: AppState()) {
            await manager.prepare($0)
        }
        let begin = Task { try await controller.begin(language: .auto, terms: [], includeWordConfidence: false, using: .nemotronStreaming) }
        while !beginGate.isWaiting {
            await Task.yield()
        }
        controller.cancel()
        await #expect(throws: CancellationError.self) { try await begin.value }
        var unloaded = false
        manager.onEngineUnloaded = { _ in unloaded = true }
        await manager.requestInactiveEngineUnload()
        #expect(!unloaded)
        #expect(manager.isInUse(.nemotronStreaming))
        #expect(await manager.removeDownload(.nemotronStreaming) == false)
        let batch = Task { try await manager.transcribe([0], language: .auto, using: .nemotronStreaming) }
        // With shared serialization the batch must queue, not enter the old
        // session. Release the abandoned begin only after proving it is queued.
        let sessions = EngineSessionGate.shared(for: engine)
        while sessions.waitingCount == 0 {
            await Task.yield()
        }
        #expect(!batchGate.isWaiting)
        #expect(await engine.begins == 1)
        #expect(manager.isInUse(.nemotronStreaming))
        beginGate.release()
        while !batchGate.isWaiting {
            await Task.yield()
        }
        #expect(await engine.finishes == 1)
        #expect(!unloaded)
        batchGate.release()
        let transcript = try await batch.value
        #expect(transcript.text == "session2")
        while !unloaded {
            await Task.yield()
        }
    }
}
