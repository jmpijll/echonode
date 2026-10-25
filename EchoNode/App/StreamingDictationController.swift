import Foundation

/// Owns a streaming (v1.2) dictation's live session lifecycle: starting it,
/// wiring live text into `AppState`, and closing it into a final
/// `Transcript`. Deliberately separate from `DictationCoordinator`, which
/// still owns everything downstream (cleanup pipeline, AI polish,
/// insertion, history) — session management and the rest of the dictation
/// pipeline are genuinely different concerns, and splitting them also kept
/// `DictationCoordinator.swift` under SwiftLint's file-length limit as this
/// feature grew it, the same reason M5 split Settings into per-tab files.
@MainActor final class StreamingDictationController {
    /// One entry per streaming-capable `TranscriptionEngineKind` (v1.2:
    /// Nemotron; M39: Apple Speech Streaming) — `begin(...)` picks which to
    /// drive per session; only one is ever active at a time, so there's no
    /// need for more than one live session's worth of feed/task state below.
    private let engines: [TranscriptionEngineKind: any StreamingTranscriptionEngine]
    private let appState: AppState
    /// Loads a restored engine's model before its first session in this
    /// process (`ModelManager.prepare`: a no-op once loaded, joins an
    /// in-flight load) — a persisted "downloaded" status says nothing about
    /// whether this process has loaded it yet. `false` means it could not be.
    private let prepare: (TranscriptionEngineKind) async -> Bool
    /// The active session's engine, set by `begin` and cleared by `finish` —
    /// `finish()` needs to know which engine to close without the caller
    /// having to repeat the kind it already passed to `begin`.
    private var activeEngine: (any StreamingTranscriptionEngine)?
    /// The live session's chunk feed (M25 review fix): captured chunks are
    /// yielded into this stream by the tap callback and consumed by exactly
    /// one task, so they reach `appendSamples` strictly in arrival order.
    /// The previous shape — an unstructured `Task { appendSamples(...) }`
    /// per chunk — had no ordering guarantee at all (unstructured tasks
    /// aren't FIFO by contract, only usually in practice), and a chunk task
    /// still queued when `finish()` ran could silently miss the session
    /// entirely; `finish()` now drains this stream deterministically first.
    private var feedContinuation: AsyncStream<[Float]>.Continuation?
    private var feedTask: Task<Void, Never>?

    init(
        engines: [TranscriptionEngineKind: any StreamingTranscriptionEngine],
        appState: AppState,
        prepare: @escaping (TranscriptionEngineKind) async -> Bool
    ) {
        self.engines = engines
        self.appState = appState
        self.prepare = prepare
    }

    /// Starts a session on `kind`'s engine and returns the tap callback
    /// `AudioCaptureService.start(onSamples:)` needs to forward audio into
    /// it. Throws if the engine can't be prepared, the session itself fails to
    /// start, or `kind` isn't a streaming-capable engine (a caller bug —
    /// `DictationCoordinator` only calls this for `kind.isStreaming`). A
    /// failed begin leaves the controller with no active session.
    func begin(
        language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool, using kind: TranscriptionEngineKind
    ) async throws -> @Sendable ([Float]) -> Void {
        guard let engine = engines[kind] else { throw TranscriptionError.notReady }
        guard await prepare(kind) else { throw TranscriptionError.notReady }
        appState.liveTranscript = ""
        try await engine.beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        activeEngine = engine
        await engine.setPartialCallback { [weak appState] text in
            Task { @MainActor in appState?.liveTranscript = text }
        }
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
        feedContinuation = continuation
        feedTask = Task {
            for await samples in stream {
                do {
                    try await engine.appendSamples(samples)
                } catch {
                    Log.asr.error("Streaming chunk failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return { samples in continuation.yield(samples) }
    }

    /// Closes a session whose transcript nobody will use (the microphone
    /// failed to start, or the dictation ended before capture began). Safe to
    /// call with no session.
    func abort() async {
        _ = try? await finish()
    }

    /// Closes the session and returns the final transcript. Always clears
    /// the live-text HUD line, even on failure. Ends the chunk feed and
    /// waits for every already-captured chunk to reach the engine *before*
    /// finishing the session — audio the tap delivered can no longer be
    /// lost to a still-queued append racing the finish.
    func finish() async throws -> Transcript {
        defer { appState.liveTranscript = "" }
        feedContinuation?.finish()
        feedContinuation = nil
        await feedTask?.value
        feedTask = nil
        guard let engine = activeEngine else { throw TranscriptionError.notReady }
        activeEngine = nil
        return try await engine.finishSession()
    }
}
