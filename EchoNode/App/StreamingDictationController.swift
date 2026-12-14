import Foundation

/// Owns each streaming attempt independently. Cancellation releases the caller
/// without waiting for an SDK load. An engine-wide lease covers each session,
/// including late cleanup, across live and batch callers.
///
/// The captured-chunk stream is deliberately unbounded: every chunk must reach
/// the engine in order, so a bounded policy would silently drop speech and
/// return a transcript with holes. A slow engine delays live text instead; the
/// authoritative final audio is accumulated separately by capture and is never
/// lost. See `RecordingTranscription` for the bounded speculative preview.
@MainActor final class StreamingDictationController {
    private final class Attempt {
        let id = UUID()
        let deadline: AutoStopTimer
        var waiter: CheckedContinuation<Void, Error>?
        var preparation: Task<Void, Never>?
        var start: Task<Void, Never>?
        var engine: (any StreamingTranscriptionEngine)?
        var lease: (gate: EngineSessionGate, id: UUID)?
        var continuation: AsyncStream<[Float]>.Continuation?
        var feed: Task<Void, Never>?
        /// The first non-cancellation error from `appendSamples`, rethrown by
        /// `finish()` so a failed stream can't pass as a complete transcript.
        var feedError: (any Error)?

        init(clock: any Clock<Duration>) {
            deadline = AutoStopTimer(clock: clock)
        }
    }

    private let engines: [TranscriptionEngineKind: any StreamingTranscriptionEngine]
    private let appState: AppState
    private let prepare: (TranscriptionEngineKind) async -> Bool
    private let clock: any Clock<Duration>
    private let preparationTimeout: Duration
    private var current: Attempt?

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
        let attempt = Attempt(clock: clock)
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
        let gate = EngineSessionGate.shared(for: engine)
        let start = Task {
            do {
                let lease = try await gate.acquire()
                // This task owns the lease until adoption or late cleanup.
                // Cancellation never releases a session still inside an SDK call.
                var adopted = false
                defer {
                    if !adopted {
                        gate.release(lease)
                    }
                }
                guard current?.id == attempt.id, !Task.isCancelled else { return }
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
                attempt.lease = (gate, lease)
                adopted = true
                attempt.engine = engine
                startFeed(attempt, engine: engine, input: input)
                attempt.deadline.cancel()
                attempt.waiter?.resume()
                attempt.waiter = nil
            } catch {
                guard current?.id == attempt.id else { return }
                discard(error: error)
            }
        }
        attempt.start = start
    }

    /// Consumes captured chunks in order. A chunk the engine rejects stops the
    /// feed and is remembered for `finish()` to rethrow, rather than letting a
    /// truncated stream pass as a complete transcript.
    private func startFeed(_ attempt: Attempt, engine: any StreamingTranscriptionEngine, input: AsyncStream<[Float]>) {
        attempt.feed = Task {
            for await samples in input {
                guard !Task.isCancelled else { break }
                do {
                    try await engine.appendSamples(samples)
                } catch {
                    // Only the controller cancelling or discarding this feed is
                    // expected; that is not an engine failure.
                    guard !Task.isCancelled else { break }
                    // An engine-thrown CancellationError on a live feed is still
                    // a failure: recording it keeps `finish()` honest.
                    Log.asr.error("Streaming chunk failed: \(error.localizedDescription, privacy: .public)")
                    attempt.feedError = error
                    // Nobody reads the input after this point; finish it so the
                    // capture side stops buffering audio into an open stream.
                    attempt.continuation?.finish()
                    break
                }
            }
        }
    }

    /// Synchronously invalidates the generation and resumes preparation's
    /// waiter, even when the SDK ignores cancellation. Cleanup owns only the
    /// discarded session and never changes a later attempt's state or text.
    /// The returned task completes that cleanup, which callers may await.
    @discardableResult
    func cancel() -> Task<Void, Never>? {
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
        return Task {
            await attempt.feed?.value
            _ = try? await engine.finishSession()
            if let lease = attempt.lease {
                lease.gate.release(lease.id)
            }
        }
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
            defer {
                if let lease = attempt.lease {
                    lease.gate.release(lease.id)
                }
            }
            if let feedError = attempt.feedError {
                // The engine never received the rest of the recording: close the
                // session, then fail instead of returning a truncated transcript.
                _ = try? await engine.finishSession()
                throw feedError
            }
            return try await engine.finishSession()
        }
        return try await finish.value
    }
}
