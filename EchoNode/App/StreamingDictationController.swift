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
        let engine = streamingEngine
        return { samples in
            Task {
                do {
                    try await engine.appendSamples(samples)
                } catch {
                    Log.asr.error("Streaming chunk failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// Closes the session and returns the final transcript. Always clears
    /// the live-text HUD line, even on failure.
    func finish() async throws -> Transcript {
        defer { appState.liveTranscript = "" }
        return try await streamingEngine.finishSession()
    }
}
