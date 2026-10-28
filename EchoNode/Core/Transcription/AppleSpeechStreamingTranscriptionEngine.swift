import Accelerate
import AVFoundation
import FluidAudio
import Speech

/// Live streaming transcription via Apple's on-device `SpeechAnalyzer`
/// buffer-sequence path (`inputSequence:`) — a second, independent
/// streaming engine alongside `NemotronStreamingEngine`, both conforming to
/// `StreamingTranscriptionEngine` so `StreamingDictationController` can
/// drive either one uniformly.
///
/// Shares `AppleSpeechTranscriptionEngine`'s locale resolution
/// (`DictationTranscriber.supportedLocale(equivalentTo:)`) and
/// vocabulary-boosting mechanism (`AnalysisContext.contextualStrings`)
/// — both operate at `DictationTranscriber`/`AnalysisContext` construction,
/// independent of whether the input is a file or a live buffer sequence.
///
/// **A deliberate difference from the batch engine**: samples must be
/// Int16 PCM, not this app's usual Float32 — the buffer-sequence path
/// rejects Float32 with a precondition failure (`"Audio sample data
/// must be 16-bit signed integers"`), unlike the file-based path, which
/// accepts Float32 CAF.
///
/// **Reporting must be requested explicitly.** `.shortDictation` (the batch
/// engine's default preset) reports exactly one whole-transcript result at
/// the very end — real streaming needs the explicit initializer with
/// `reportingOptions: [.volatileResults, .frequentFinalization]`, which
/// produces an incremental, growing transcript.
protocol AppleSpeechStreamingSession: Actor {
    func appendSamples(_ samples: [Float]) async throws
    func finishSession() async throws -> Transcript
    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async
    func cancel() async
}

actor AppleSpeechStreamingTranscriptionEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    typealias SessionLoader = @Sendable (DictationLanguage, [VocabularyBoostTerm], Bool) async throws -> any AppleSpeechStreamingSession
    private let loadSession: SessionLoader
    private var session: (any AppleSpeechStreamingSession)?
    private var loadGeneration = LoadGeneration()

    init(installAssets: Bool = true, loadSession: SessionLoader? = nil) {
        self.loadSession = loadSession ?? { language, terms, confidence in
            let session = SpeechAnalyzerStreamingSession(installAssets: installAssets)
            try await session.beginSession(language: language, terms: terms, includeWordConfidence: confidence)
            return session
        }
    }

    #if DEBUG
        var backendIdentity: ObjectIdentifier? {
            session.map(ObjectIdentifier.init)
        }
    #endif

    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
    }

    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        let token = try loadGeneration.begin()
        let abandoned = session
        session = nil
        await abandoned?.cancel()
        try loadGeneration.check(token)
        let candidate = try await loadSession(language, terms, includeWordConfidence)
        do {
            try loadGeneration.check(token)
        } catch {
            await candidate.cancel()
            throw error
        }
        session = candidate
    }

    func appendSamples(_ samples: [Float]) async throws {
        guard let session else { throw TranscriptionError.notReady }
        try await session.appendSamples(samples)
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        await session?.setPartialCallback(callback)
    }

    func finishSession() async throws -> Transcript {
        guard let session else { throw TranscriptionError.notReady }
        let token = loadGeneration.current
        do {
            let transcript = try await session.finishSession()
            try loadGeneration.check(token)
            self.session = nil
            return transcript
        } catch {
            if loadGeneration.isCurrent(token) {
                self.session = nil
            }
            await session.cancel()
            throw error
        }
    }

    func transcribe(
        _ samples: [Float],
        language: DictationLanguage,
        terms: [VocabularyBoostTerm],
        includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language, terms: terms, includeWordConfidence: includeWordConfidence)
        try await appendSamples(samples)
        return try await finishSession()
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}

    /// One `TokenTiming` per `AttributedString` run — identical to
    /// `AppleSpeechTranscriptionEngine.tokenTimings(from:)`, duplicated
    /// rather than shared: small logic owned by two siblings, not worth a
    /// shared abstraction.
    fileprivate nonisolated static func tokenTimings(from result: DictationTranscriber.Result) -> [TokenTiming] {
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

    fileprivate nonisolated static let int16Format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: AudioTapProcessor.targetSampleRate, channels: 1, interleaved: false
    )

    /// Bulk Float32→Int16 conversion with round-then-clamp semantics.
    /// `vDSP.floatingPointToInteger` does not itself saturate on values that
    /// overflow the scaled range: without the explicit `vDSP.clip` below,
    /// ±infinity wraps to nonsense Int16 bit patterns instead of clamping.
    /// Non-finite input (never expected from a live mic tap) is clipped
    /// rather than trapping.
    nonisolated static func int16Samples(from samples: [Float]) -> [Int16] {
        let scaled = vDSP.multiply(Float(Int16.max), samples)
        let clipped = vDSP.clip(scaled, to: Float(Int16.min) ... Float(Int16.max))
        return vDSP.floatingPointToInteger(clipped, integerType: Int16.self, rounding: .towardNearestInteger)
    }
}

private actor SpeechAnalyzerStreamingSession: AppleSpeechStreamingSession {
    private let installAssets: Bool
    init(installAssets: Bool) {
        self.installAssets = installAssets
    }

    private var analyzer: SpeechAnalyzer?
    private var feedContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Error>?
    private var partialCallback: (@Sendable (String) -> Void)?
    private var assembler = PhraseAssembler()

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
        // A bare language code needs resolving to a real, region-qualified
        // locale before `DictationTranscriber` will accept it.
        let requestedLocale = language.isoCode.map { Locale(identifier: $0) } ?? Locale.current
        let locale = await DictationTranscriber.supportedLocale(equivalentTo: requestedLocale) ?? requestedLocale
        let transcriber = DictationTranscriber(
            locale: locale,
            contentHints: [.shortForm],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: includeWordConfidence ? [.audioTimeRange, .transcriptionConfidence] : []
        )

        if !installAssets, await AssetInventory.status(forModules: [transcriber]) != .installed {
            throw TranscriptionError.notReady
        }
        if installAssets, let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        try Task.checkCancellation()
        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms.map(\.text)]
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        feedContinuation = continuation

        // A volatile result is the whole current phrase so far; a final one
        // closes it. `PhraseAssembler` keeps every finalized phrase, so the
        // transcript spans the whole session rather than its last phrase.
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    guard !Task.isCancelled else { return }
                    assembler.apply(
                        range: result.range, isFinal: result.isFinal, text: String(result.text.characters),
                        timings: includeWordConfidence ? AppleSpeechStreamingTranscriptionEngine.tokenTimings(from: result) : nil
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
        guard let format = AppleSpeechStreamingTranscriptionEngine.int16Format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let converted = AppleSpeechStreamingTranscriptionEngine.int16Samples(from: samples)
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

    func cancel() async {
        await discardSession()
    }
}
