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
    private let streamingEngine: NemotronStreamingEngine
    private let appState: AppState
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

    init(streamingEngine: NemotronStreamingEngine, appState: AppState) {
        self.streamingEngine = streamingEngine
        self.appState = appState
    }

    /// Starts a session and returns the tap callback
    /// `AudioCaptureService.start(onSamples:)` needs to forward audio into
    /// it. Throws if the session itself fails to start.
    func begin(language: DictationLanguage) async throws -> @Sendable ([Float]) -> Void {
        appState.liveTranscript = ""
        try await streamingEngine.beginSession(language: language)
        await streamingEngine.setPartialCallback { [weak appState] text in
            Task { @MainActor in appState?.liveTranscript = text }
        }
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
        feedContinuation = continuation
        let engine = streamingEngine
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
        return try await streamingEngine.finishSession()
    }
}
