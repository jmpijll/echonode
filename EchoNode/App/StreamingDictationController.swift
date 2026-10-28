import Foundation

/// Owns each streaming attempt independently. Cancellation releases the caller
/// without waiting for an SDK load; only session creation/cleanup is serialized
/// per engine, so a late session can never close its successor.
@MainActor final class StreamingDictationController {
    private final class Attempt {
        let id = UUID()
        let kind: TranscriptionEngineKind
        let deadline: AutoStopTimer
        var waiter: CheckedContinuation<Void, Error>?
        var preparation: Task<Void, Never>?
        var start: Task<Void, Never>?
        var engine: (any StreamingTranscriptionEngine)?
        var continuation: AsyncStream<[Float]>.Continuation?
        var feed: Task<Void, Never>?

        init(kind: TranscriptionEngineKind, clock: any Clock<Duration>) {
            self.kind = kind
            deadline = AutoStopTimer(clock: clock)
        }
    }

    private let engines: [TranscriptionEngineKind: any StreamingTranscriptionEngine]
    private let appState: AppState
    private let prepare: (TranscriptionEngineKind) async -> Bool
    private let clock: any Clock<Duration>
    private let preparationTimeout: Duration
    private var current: Attempt?
    private var sessionTails: [TranscriptionEngineKind: Task<Void, Never>] = [:]

    init(
        engines: [TranscriptionEngineKind: any StreamingTranscriptionEngine], appState: AppState,
        clock: any Clock<Duration> = ContinuousClock(), preparationTimeout: Duration = .seconds(60),
        prepare: @escaping (TranscriptionEngineKind) async -> Bool
    ) {
        self.engines = engines
        self.appState = appState
        self.clock = clock
        self.preparationTimeout = preparationTimeout
        self.prepare = prepare
    }

    func begin(
        language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool, using kind: TranscriptionEngineKind
    ) async throws -> @Sendable ([Float]) -> Void {
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
        try await begin(
            language: language,
            terms: terms,
            includeWordConfidence: includeWordConfidence,
            using: kind,
            input: stream,
            ownedContinuation: continuation
        )
        return { samples in continuation.yield(samples) }
    }

    func begin(
        language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool, using kind: TranscriptionEngineKind,
        input: AsyncStream<[Float]>, ownedContinuation: AsyncStream<[Float]>.Continuation? = nil
    ) async throws {
        try Task.checkCancellation()
        guard let engine = engines[kind] else { throw TranscriptionError.notReady }
        cancel()
        let attempt = Attempt(kind: kind, clock: clock)
        attempt.continuation = ownedContinuation
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else { waiter.resume(throwing: CancellationError())
                    return
                }
                attempt.waiter = waiter
                current = attempt
                attempt.deadline.schedule(after: preparationTimeout) { [weak self] in
                    guard self?.current?.id == attempt.id else { return }
                    _ = self?.discard(error: TranscriptionError.notReady)
                }
                attempt.preparation = Task { [weak self] in
                    guard let self else { return }
                    let ready = await prepare(kind)
                    guard current?.id == attempt.id, !Task.isCancelled else { return }
                    guard ready else { discard(error: TranscriptionError.notReady)
                        return
                    }
                    enqueueSession(attempt, engine: engine, input: input) {
                        try await engine.beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.current?.id == attempt.id else { return }
                self?.cancel()
            }
        }
    }

    private func enqueueSession(
        _ attempt: Attempt, engine: any StreamingTranscriptionEngine, input: AsyncStream<[Float]>,
        beginSession: @escaping () async throws -> Void
    ) {
        let previous = sessionTails[attempt.kind]
        let start = Task {
            await previous?.value
            guard current?.id == attempt.id, !Task.isCancelled else { return }
            do {
                try await beginSession()
                guard current?.id == attempt.id, !Task.isCancelled else {
                    _ = try? await engine.finishSession()
                    return
                }
                await engine.setPartialCallback { [weak controller = self] text in
                    Task { @MainActor in
                        guard controller?.current?.id == attempt.id else { return }
                        controller?.appState.liveTranscript = text
                    }
                }
                guard current?.id == attempt.id, !Task.isCancelled else {
                    _ = try? await engine.finishSession()
                    return
                }
                appState.liveTranscript = ""
                attempt.engine = engine
                attempt.feed = Task {
                    for await samples in input {
                        guard !Task.isCancelled else { break }
                        do {
                            try await engine.appendSamples(samples)
                        } catch {
                            Log.asr.error("Streaming chunk failed: \(error.localizedDescription, privacy: .public)")
                        }
                    }
                }
                attempt.deadline.cancel()
                attempt.waiter?.resume()
                attempt.waiter = nil
            } catch {
                guard current?.id == attempt.id else { return }
                discard(error: error)
            }
        }
        attempt.start = start
        sessionTails[attempt.kind] = start
    }

    /// Synchronously invalidates the generation and resumes preparation's
    /// waiter, even when the SDK ignores cancellation. Cleanup owns only the
    /// discarded session and never changes a later attempt's state or text.
    func cancel() {
        discard(error: CancellationError())
    }

    @discardableResult
    private func discard(error: Error) -> Task<Void, Never>? {
        guard let attempt = current else { return nil }
        current = nil
        appState.liveTranscript = ""
        attempt.deadline.cancel()
        attempt.preparation?.cancel()
        attempt.start?.cancel()
        attempt.continuation?.finish()
        attempt.feed?.cancel()
        attempt.waiter?.resume(throwing: error)
        attempt.waiter = nil
        guard let engine = attempt.engine else { return attempt.start }
        let cleanup = Task {
            await attempt.feed?.value
            _ = try? await engine.finishSession()
        }
        sessionTails[attempt.kind] = cleanup
        return cleanup
    }

    func abort() async {
        await discard(error: CancellationError())?.value
    }

    func finish() async throws -> Transcript {
        guard let attempt = current, let engine = attempt.engine else { throw TranscriptionError.notReady }
        current = nil
        appState.liveTranscript = ""
        attempt.continuation?.finish()
        let finish = Task {
            await attempt.feed?.value
            return try await engine.finishSession()
        }
        sessionTails[attempt.kind] = Task { _ = try? await finish.value }
        return try await finish.value
    }
}
