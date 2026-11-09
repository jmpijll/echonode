import Foundation

/// The "captured samples → `CaptureOutcome`" stage of a dictation: VAD trim
/// (batch path), per-app override resolution, transcription, vocabulary
/// boosting, and the `DictationEnhancer` hand-off — everything between
/// `audio.stop()` and having a finished outcome in hand.
///
/// `DictationCoordinator` owns the begin/end lifecycle, insertion, and
/// history; previews and prepared polish belong only to the active recording.
@MainActor
final class DictationOutcomeBuilder {
    let settings: SettingsStore
    let vad: any VoiceActivityDetecting
    let modelManager: ModelManager
    let appOverrides: AppOverrideStore
    let enhancer: DictationEnhancer
    let streamingController: StreamingDictationController
    let vocabulary: VocabularyStore
    let vocabularyBoosting: VocabularyBoostingModel
    let contextReader: FieldContextReader

    var recordingPreview: RecordingTranscription?
    var recordingPolish: RecordingPolish?
    var recordingField: PinnedField?
    var recordingRecognition: RecordingRecognition?

    init(
        settings: SettingsStore,
        vad: any VoiceActivityDetecting,
        modelManager: ModelManager,
        appOverrides: AppOverrideStore,
        enhancer: DictationEnhancer,
        streamingController: StreamingDictationController,
        vocabulary: VocabularyStore,
        vocabularyBoosting: VocabularyBoostingModel,
        contextReader: FieldContextReader = FieldContextReader()
    ) {
        self.settings = settings
        self.vad = vad
        self.modelManager = modelManager
        self.appOverrides = appOverrides
        self.enhancer = enhancer
        self.streamingController = streamingController
        self.vocabulary = vocabulary
        self.vocabularyBoosting = vocabularyBoosting
        self.contextReader = contextReader
    }

    /// A closure that reads `field`'s text for polish when the enhancer calls
    /// it, or `nil` when there is no field to read (see `FieldContextReader`).
    func polishContext(for field: PinnedField?) -> (@MainActor () -> String?)? {
        guard let field else { return nil }
        return { [contextReader] in contextReader.contextForPolish(in: field) }
    }

    /// `trimmedSamples` is the
    /// same VAD-trimmed audio the transcription itself used — `nil` only on
    /// the `.silence` path, where there's no trimmed audio to speak of.
    /// Exists so `DictationCoordinator` can hand voice lock the *trimmed*
    /// samples instead of the raw, untrimmed recording: leading/trailing
    /// silence measurably corrupts the speaker embedding — even 1.5s of
    /// padding per side produced a same-clip self-distance (0.86) worse than
    /// any impostor match seen in validation (0.31) — so untrimmed samples
    /// are a real false-reject risk.
    func transcribeOutcome(
        from samples: [Float], to destination: InsertionDestination
    ) async -> (outcome: CaptureOutcome, trimmedSamples: [Float]?) {
        let (bundleID, url) = (destination.bundleID, destination.url)
        let field = contextReader.pin(destination)
        let prepared = await finishRecordingPreview()
        #if DEBUG
            let vadInterval = LatencySignposts.begin(.vad)
        #endif
        let speech = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: settings.whisperModeEnabled)
        #if DEBUG
            LatencySignposts.end(.vad, vadInterval)
        #endif
        guard let trimmed = speech, trimmed.count >= SpeechTrimming.minimumTranscribableSamples
        else {
            return (.silence, nil)
        }
        let duration = Double(trimmed.count) / AudioTapProcessor.targetSampleRate
        let engine = appOverrides.transcriptionEngine(forBundleID: bundleID, url: url, fallback: settings.transcriptionEngine)
        let language = appOverrides.language(forBundleID: bundleID, url: url, fallback: settings.dictationLanguage)
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, url: url, fallback: settings.cleanupIntensity)
        do {
            let terms = currentVocabularyTerms
            var transcript: Transcript
            do {
                #if DEBUG
                    let engineInterval = LatencySignposts.begin(.engine)
                    defer { LatencySignposts.end(.engine, engineInterval) }
                #endif
                if terms.isEmpty, let recognized = prepared.recognition?.matching(trimmed, language: language, engine: engine) {
                    transcript = recognized
                } else {
                    transcript = try await modelManager.transcribe(
                        trimmed, language: language, using: engine, terms: terms,
                        includeWordConfidence: settings.uncertainWordsMode.tracksWordConfidence
                    )
                }
            }
            transcript = await boosted(transcript, terms: terms, audioSamples: trimmed)
            transcript = withDetectedLanguage(transcript)
            let resolution = DictationResolution(
                language: language, intensity: intensity, fieldContext: polishContext(for: field), bundleID: bundleID
            )
            let outcome = await enhancer.enhanceAndPolish(
                transcript, resolution: resolution, duration: duration, engine: engine, recordingPolish: prepared.polish
            )
            return (outcome, trimmed)
        } catch {
            Log.asr.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            return (.failed(error.localizedDescription), trimmed)
        }
    }

    /// Runs a kept recording through `engine` (Library → Transcribe Again): the
    /// same recognition, boosting and cleanup as a live dictation, minus what
    /// only makes sense live — no VAD trim (the stored audio was trimmed when
    /// it was kept) and no field context. The language and cleanup level are
    /// resolved for the app the dictation went into, as they were then.
    func retranscribedOutcome(
        from samples: [Float], engine: TranscriptionEngineKind, bundleID: String?
    ) async -> CaptureOutcome {
        guard samples.count >= SpeechTrimming.minimumTranscribableSamples else { return .silence }
        let duration = Double(samples.count) / AudioTapProcessor.targetSampleRate
        let language = appOverrides.language(forBundleID: bundleID, url: nil, fallback: settings.dictationLanguage)
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, url: nil, fallback: settings.cleanupIntensity)
        do {
            let terms = currentVocabularyTerms
            var transcript = try await modelManager.transcribe(
                samples, language: language, using: engine, terms: terms, includeWordConfidence: false
            )
            transcript = await boosted(transcript, terms: terms, audioSamples: samples)
            transcript = withDetectedLanguage(transcript)
            let resolution = DictationResolution(language: language, intensity: intensity, fieldContext: nil, bundleID: bundleID)
            return await enhancer.enhanceAndPolish(transcript, resolution: resolution, duration: duration, engine: engine)
        } catch {
            Log.asr.error("Transcribing a kept recording again failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// The streaming counterpart to `transcribeOutcome` — the ASR
    /// already ran live during recording via `appendSamples`; this just
    /// closes the session. No VAD trim needed: an all-silence recording
    /// simply comes back as empty text, falling into the same "no words
    /// recognized" status the non-streaming path already has for that case.
    /// Takes the complete raw `samples` (not just a count) so
    /// vocabulary boosting has the same full audio the batch path uses.
    /// `engine` is which streaming engine actually ran this session.
    ///
    /// Always returns `nil` for `trimmedSamples` — the streaming path
    /// has no VAD trim step at all, so there's nothing trimmed to hand
    /// back; callers needing "the best available samples" for something
    /// like voice lock fall back to the raw recording for a streaming
    /// dictation. A standing asymmetry versus the batch path, not an
    /// oversight.
    func streamingOutcome(
        samples: [Float], language: DictationLanguage, engine: TranscriptionEngineKind, destination: InsertionDestination
    ) async -> (outcome: CaptureOutcome, trimmedSamples: [Float]?) {
        let (bundleID, url) = (destination.bundleID, destination.url)
        let field = contextReader.pin(destination)
        let duration = Double(samples.count) / AudioTapProcessor.targetSampleRate
        let intensity = appOverrides.cleanupIntensity(forBundleID: bundleID, url: url, fallback: settings.cleanupIntensity)
        do {
            var transcript: Transcript
            do {
                #if DEBUG
                    let engineInterval = LatencySignposts.begin(.engine)
                    defer { LatencySignposts.end(.engine, engineInterval) }
                #endif
                transcript = try await streamingController.finish()
            }
            transcript = await boosted(transcript, terms: currentVocabularyTerms, audioSamples: samples)
            transcript = withDetectedLanguage(transcript)
            let resolution = DictationResolution(
                language: language, intensity: intensity, fieldContext: polishContext(for: field), bundleID: bundleID
            )
            let outcome = await enhancer.enhanceAndPolish(transcript, resolution: resolution, duration: duration, engine: engine)
            return (outcome, nil)
        } catch {
            Log.asr.error("Streaming transcription failed: \(error.localizedDescription, privacy: .public)")
            return (.failed(error.localizedDescription), nil)
        }
    }

    /// The vocabulary terms a dictation should use right now — resolved from
    /// the same toggle/store `transcribeOutcome` already reads. Exposed
    /// so `DictationCoordinator` can resolve terms *before* a
    /// streaming session begins, not just after it ends: Apple Speech
    /// Streaming needs contextualStrings at session construction; Nemotron
    /// tries streaming CTC boosting before its post-hoc fallback.
    var currentVocabularyTerms: [VocabularyBoostTerm] {
        settings.vocabularyBoostingEnabled ? vocabulary.allTerms() : []
    }

    /// Post-hoc acoustic CTC rescoring for Parakeet/Nemotron, using the
    /// complete audio and this transcript's own token timings —
    /// `VocabularyBooster.rescore` already no-ops (returns `transcript.text`
    /// unchanged) when `terms` is empty or `tokenTimings` is `nil` (always
    /// true for Whisper, which ignores vocabulary terms), so this is always safe
    /// to call, whichever engine actually ran.
    private func boosted(_ transcript: Transcript, terms: [VocabularyBoostTerm], audioSamples: [Float]) async -> Transcript {
        guard !terms.isEmpty, !transcript.vocabularyApplied else { return transcript }
        let text = await VocabularyBooster.rescore(
            transcript: transcript.text, tokenTimings: transcript.tokenTimings,
            audioSamples: audioSamples, terms: terms, model: vocabularyBoosting
        )
        return Transcript(text: text, detectedLanguageCode: transcript.detectedLanguageCode, tokenTimings: transcript.tokenTimings)
    }

    /// A free, engine-agnostic detected-language signal computed from
    /// the finished transcript's own text (see `TranscriptLanguageDetector`'s
    /// doc comment) — takes over as the value `EnhancementLanguage.resolve`/
    /// `PolishPromptBuilder.languageHint` see downstream, in place of
    /// whichever engine-specific value (if any — only Whisper/Nemotron ever
    /// set one) `transcript.detectedLanguageCode` already carried. Falls
    /// back to that engine-specific value only if the universal detector
    /// itself has nothing confident to say (very short/empty text).
    func withDetectedLanguage(_ transcript: Transcript) -> Transcript {
        let detected = TranscriptLanguageDetector.detect(transcript.text) ?? transcript.detectedLanguageCode
        guard detected != transcript.detectedLanguageCode else { return transcript }
        var result = transcript
        result.detectedLanguageCode = detected
        return result
    }
}
