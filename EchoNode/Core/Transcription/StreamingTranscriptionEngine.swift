/// The shape shared by every engine capable of live, in-progress
/// transcription — `NemotronStreamingEngine` and
/// `AppleSpeechStreamingTranscriptionEngine`. The begin/feed/finish session
/// shape is identical between them, so `StreamingDictationController` holds
/// `any StreamingTranscriptionEngine` instead of duplicating its
/// feed-ordering/live-text-wiring logic per engine.
///
/// `terms`/`includeWordConfidence` are part of `beginSession` here — unlike
/// `TranscriptionEngine.transcribe`, where only Apple Speech consumes `terms`
/// at the call itself and Whisper/Apple Speech consume `includeWordConfidence`
/// — because Apple Speech's vocabulary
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
