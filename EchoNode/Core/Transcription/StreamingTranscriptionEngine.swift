/// The shape shared by every engine capable of live, in-progress
/// transcription — `NemotronStreamingEngine` (v1.2) and
/// `AppleSpeechStreamingTranscriptionEngine` (M39). Extracted when the
/// second implementation arrived: `StreamingDictationController` previously
/// held a concrete `NemotronStreamingEngine` reference directly, since there
/// was only one; with two, the begin/feed/finish session shape genuinely is
/// identical between them (ADR 0006's "only factor out what's genuinely
/// identical" bar), so the controller now holds `any StreamingTranscriptionEngine`
/// instead of duplicating its whole feed-ordering/live-text-wiring logic per engine.
///
/// `terms`/`includeWordConfidence` are part of `beginSession` here — unlike
/// `TranscriptionEngine.transcribe`, where only Whisper/Apple Speech actually
/// consume them at the call itself — because Apple Speech's vocabulary
/// boosting (`AnalysisContext.contextualStrings`) and confidence reporting
/// (`ResultAttributeOption.transcriptionConfidence`) both have to be set at
/// `DictationTranscriber` construction time, before any audio arrives, not
/// post-hoc the way Nemotron's CTC rescoring runs. Nemotron's own
/// implementation ignores both, matching how it already ignores them in its
/// `TranscriptionEngine.transcribe` conformance.
protocol StreamingTranscriptionEngine: Actor {
    /// Begins a fresh streaming session. Must be called before
    /// `appendSamples`/`finishSession`.
    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws

    /// Feeds one chunk of 16 kHz mono Float32 samples — safe to call
    /// repeatedly as audio arrives live.
    func appendSamples(_ samples: [Float]) async throws

    /// Ends the session and returns the final transcript.
    func finishSession() async throws -> Transcript

    /// Registers a callback for live partial-text updates during an active
    /// session. `StreamingDictationController` wires this to
    /// `AppState.liveTranscript`.
    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async
}
