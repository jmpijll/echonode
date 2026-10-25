import Accelerate
import AVFoundation
import FluidAudio
import Speech

/// Live streaming transcription via Apple's on-device `SpeechAnalyzer`
/// buffer-sequence path (`inputSequence:`, M39) — a second, independent
/// streaming engine alongside `NemotronStreamingEngine`, both conforming to
/// `StreamingTranscriptionEngine` so `StreamingDictationController` can
/// drive either one uniformly. Verified inside a real signed build before
/// being written — see `docs/RESEARCH.md`'s M39 entry for the full method.
///
/// Reuses `AppleSpeechTranscriptionEngine`'s locale-resolution fix (M38.1,
/// `DictationTranscriber.supportedLocale(equivalentTo:)`) and
/// vocabulary-boosting mechanism (M38, `AnalysisContext.contextualStrings`)
/// — both operate at `DictationTranscriber`/`AnalysisContext` construction,
/// independent of whether the input ends up being a file or a live buffer
/// sequence, so they carry over unchanged.
///
/// **A real, deliberate difference from the batch engine**: samples must be
/// Int16 PCM, not this app's usual Float32 — the buffer-sequence path
/// rejects Float32 with a real precondition failure (`"Audio sample data
/// must be 16-bit signed integers"`, confirmed live during M39 research),
/// unlike the file-based path, which accepts Float32 CAF without complaint.
///
/// **Reporting must be requested explicitly.** `.shortDictation` (the batch
/// engine's default preset) reports exactly one whole-transcript result at
/// the very end — real streaming needs the explicit initializer with
/// `reportingOptions: [.volatileResults, .frequentFinalization]`, confirmed
/// live to produce a genuinely incremental, growing transcript instead.
actor AppleSpeechStreamingTranscriptionEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private var analyzer: SpeechAnalyzer?
    private var feedContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Error>?
    private var partialCallback: (@Sendable (String) -> Void)?
    private var assembler = PhraseAssembler()

    /// No engine-wide load state, same reasoning as the batch engine — see
    /// `AppleSpeechTranscriptionEngine`'s doc comment.
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        partialCallback = callback
    }

    /// Begins a fresh streaming session. `terms` feeds `contextualStrings`
    /// and `includeWordConfidence` requests `.transcriptionConfidence` —
    /// both must be known now, at construction, not later (see this type's
    /// doc comment).
    func beginSession(
        language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws {
        // M38.1's fix, unchanged: a bare language code needs resolving to a
        // real, region-qualified locale before `DictationTranscriber` will
        // accept it.
        let requestedLocale = language.isoCode.map { Locale(identifier: $0) } ?? Locale.current
        let locale = await DictationTranscriber.supportedLocale(equivalentTo: requestedLocale) ?? requestedLocale
        let transcriber = DictationTranscriber(
            locale: locale,
            contentHints: [.shortForm],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: includeWordConfidence ? [.audioTimeRange, .transcriptionConfidence] : []
        )

        if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms.map(\.text)]
        }

        // A previous session that was never finished must not leak into this one.
        await discardSession()
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        feedContinuation = continuation

        // A volatile result is the whole current phrase so far; a final one
        // closes it. `PhraseAssembler` keeps every finalized phrase, so the
        // transcript spans the whole session rather than its last phrase.
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    assembler.apply(
                        range: result.range, isFinal: result.isFinal, text: String(result.text.characters),
                        timings: includeWordConfidence ? Self.tokenTimings(from: result) : nil
                    )
                    partialCallback?(assembler.text)
                }
            } catch {
                Log.asr.error("Apple Speech streaming results failed: \(error.localizedDescription, privacy: .public)")
                throw error
            }
        }

        analyzer = SpeechAnalyzer(inputSequence: stream, modules: [transcriber], analysisContext: context)
    }

    /// Converts one chunk of 16 kHz mono Float32 samples to Int16 PCM (see
    /// this type's doc comment) and feeds it in — safe to call repeatedly as
    /// audio arrives live.
    func appendSamples(_ samples: [Float]) async throws {
        guard let feedContinuation else { throw TranscriptionError.notReady }
        guard let format = Self.int16Format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let converted = Self.int16Samples(from: samples)
        converted.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: source.count)
        }
        feedContinuation.yield(AnalyzerInput(buffer: buffer))
    }

    /// Ends the session and returns the assembled transcript. A failure
    /// while finalizing, or one the results stream reported, is thrown
    /// instead of returning whatever partial text had arrived; the session is
    /// closed either way.
    func finishSession() async throws -> Transcript {
        guard let analyzer else { throw TranscriptionError.notReady }
        feedContinuation?.finish()
        feedContinuation = nil
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await resultsTask?.value
        } catch {
            await discardSession()
            throw error
        }
        let transcript = Transcript(text: assembler.text, tokenTimings: assembler.tokenTimings)
        self.analyzer = nil
        resetSessionState()
        return transcript
    }

    /// Cancels the analyzer and results task and clears session state, so no
    /// path (failed finalize, failed results stream, an abandoned previous
    /// session) leaves a running analyzer or results task behind.
    private func discardSession() async {
        feedContinuation?.finish()
        feedContinuation = nil
        resultsTask?.cancel()
        let abandoned = analyzer
        analyzer = nil
        resetSessionState()
        await abandoned?.cancelAndFinishNow()
    }

    private func resetSessionState() {
        resultsTask = nil
        partialCallback = nil
        assembler = PhraseAssembler()
    }

    /// Convenience, feed-then-finish fallback satisfying `TranscriptionEngine`
    /// — exists only so `ModelManager`'s generic engine dictionary works
    /// uniformly; the real (live) dictation path never calls this, it drives
    /// `beginSession`/`appendSamples`/`finishSession` directly instead,
    /// matching `NemotronStreamingEngine`'s identical fallback.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        try await appendSamples(samples)
        return try await finishSession()
    }

    /// Always `nil` — same reasoning as the batch engine: there is no
    /// EchoNode-owned directory, the model is an OS-level shared asset.
    var modelDirectory: URL? {
        nil
    }

    /// A documented no-op — same reasoning as the batch engine's
    /// `removeDownload`: nothing here for EchoNode to delete.
    func removeDownload(knownDirectory: URL?) async throws {}

    /// One `TokenTiming` per `AttributedString` run — identical to
    /// `AppleSpeechTranscriptionEngine.tokenTimings(from:)`, duplicated
    /// rather than shared (ADR 0006's "three similar lines" precedent):
    /// small, genuinely-owned-by-two-siblings logic, not worth a shared
    /// abstraction for its own sake.
    private nonisolated static func tokenTimings(from result: DictationTranscriber.Result) -> [TokenTiming] {
        result.text.runs.map { run in
            let substring = String(result.text[run.range].characters)
            let range = run.audioTimeRange ?? CMTimeRange(start: .zero, duration: .zero)
            return TokenTiming(
                token: substring, tokenId: 0,
                startTime: range.start.seconds, endTime: range.end.seconds,
                confidence: Float(run.transcriptionConfidence ?? 1.0)
            )
        }
    }

    private nonisolated static let int16Format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: AudioTapProcessor.targetSampleRate, channels: 1, interleaved: false
    )

    /// Bulk Float32→Int16 conversion (audit finding, `docs/AUDIT-2026-07-30
    /// .md` §2.1 — this replaced a per-sample scalar loop, the same class of
    /// issue M25 fixed in `writeCAFFile`). Matches the old loop's
    /// round-then-clamp semantics for every representable input — verified
    /// empirically (`AppleSpeechStreamingEngineTests`) since
    /// `vDSP.floatingPointToInteger` does not itself saturate on values that
    /// overflow the scaled range: without the explicit `vDSP.clip` below,
    /// ±infinity wraps to nonsense Int16 bit patterns instead of clamping.
    /// One deliberate, safe behavior change from the old loop: the old
    /// `Int32(scaled)` trapped (crashed) on NaN/±infinity input; this clips
    /// them to silence/full-scale instead — samples from a live mic tap are
    /// never expected to be non-finite, so this only matters as a
    /// fail-open-not-crash improvement, not a real-world case.
    nonisolated static func int16Samples(from samples: [Float]) -> [Int16] {
        let scaled = vDSP.multiply(Float(Int16.max), samples)
        let clipped = vDSP.clip(scaled, to: Float(Int16.min) ... Float(Int16.max))
        return vDSP.floatingPointToInteger(clipped, integerType: Int16.self, rounding: .towardNearestInteger)
    }
}
