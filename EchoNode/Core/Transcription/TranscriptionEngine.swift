/// A finished transcript from an ASR backend.
nonisolated struct Transcript: Sendable {
    let text: String
}

nonisolated enum TranscriptionError: Error {
    /// `transcribe` was called before `prepare()` succeeded.
    case notReady
}

/// Abstracts the ASR backend (ADR 0002) so Parakeet and Whisper are
/// swappable and the pipeline is testable without a CoreML model.
protocol TranscriptionEngine: Sendable {
    /// Downloads (if needed) and loads the model. Safe to call repeatedly —
    /// implementations no-op once ready. `progress` reports 0...1 for the
    /// Models settings UI and may be called from any isolation context.
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws

    /// Whether `prepare` has completed successfully.
    var isReady: Bool { get async }

    /// Transcribes 16 kHz mono Float32 samples. `language` of `.auto` lets
    /// the backend auto-detect.
    func transcribe(_ samples: [Float], language: DictationLanguage) async throws -> Transcript
}
