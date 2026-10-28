import AVFoundation
import FluidAudio
import Speech

/// Apple's on-device `DictationTranscriber` (macOS 26) — a zero-setup
/// engine tier, built into the OS rather than downloaded and managed by
/// EchoNode the way Parakeet/Whisper/Nemotron are.
///
/// **Not `SpeechTranscriber`, on purpose.** Apple's `Speech` framework ships
/// two ASR modules; `SpeechTranscriber` is the one most public sources
/// discuss, but it has no Dutch support at all (checked against the macOS 26
/// SDK). `DictationTranscriber` supports 54 locales including `nl_NL`/`nl_BE`,
/// and its presets/content hints (`.shortDictation`, `.farField`) are tuned
/// for this app's use case.
///
/// **A real architectural difference from the other engines**: Parakeet/
/// Whisper/Nemotron each load ONE model that covers many languages via a
/// per-call language hint. `DictationTranscriber` is bound to a single
/// `Locale` at construction — there is no auto-detect and no "one instance,
/// many languages." So unlike the others, `prepare()` here does *not* try to
/// warm up a specific language (it would have to guess which one, since this
/// type has no access to `SettingsStore`) — `isReady` is simply always
/// `true`. The per-locale asset check/download happens lazily inside
/// `transcribe(_:language:terms:includeWordConfidence:)`, the first time that
/// specific locale is requested — the same "first dictation may take a
/// little longer" trade-off the Models tab's footer text tells users about.
actor AppleSpeechTranscriptionEngine: TranscriptionEngine {
    private let installAssets: Bool

    init(installAssets: Bool = true) {
        self.installAssets = installAssets
    }

    /// No engine-wide load state — see the type's doc comment.
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
    }

    /// `terms` feeds `AnalysisContext.contextualStrings`: passing a term's
    /// canonical spelling as a contextual hint is probabilistic, not
    /// guaranteed (in a live test it fixed 1 of 3 mangled terms, "fluid
    /// audio" → "FluidAudio"), and weaker than Parakeet/Nemotron's acoustic
    /// CTC rescoring.
    /// Only `text` is passed, not `aliases` — aliases are known-*wrong*
    /// variants the user wants corrected away from, not a hint for what the
    /// model should produce. Already only non-empty when the vocabulary-
    /// boosting toggle is on (`DictationOutcomeBuilder`'s gate), so no
    /// separate opt-in is needed here.
    ///
    /// Audio is written to a temporary file and fed via `SpeechAnalyzer
    /// (inputAudioFile:...)`, not the raw-buffer `inputSequence:`
    /// initializer — the file-based path reliably drains and finishes on its
    /// own (`finishAfterFile: true`); the buffer-sequence path is not
    /// guaranteed to terminate the same way and risks the results task
    /// hanging forever.
    ///
    /// `includeWordConfidence` switches `DictationTranscriber` from the
    /// opaque `.shortDictation` preset to the explicit initializer, so
    /// `attributeOptions` can request `.transcriptionConfidence`/
    /// `.audioTimeRange` — off by default since it has a small extra cost,
    /// matching Whisper's `wordTimestamps` gating. The explicit initializer's
    /// `contentHints`/`transcriptionOptions` here (`.shortForm`/
    /// `.punctuation`) produce transcripts identical to `.shortDictation`;
    /// `.shortDictation` stays the default path when confidence isn't
    /// requested.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        // No auto-detect exists in this framework at all (a real API gap,
        // not an oversight) — `.auto` falls back to the system locale, the
        // same "resolve to something sensible, never guess wrong" instinct
        // `VocabularyBooster` uses elsewhere.
        //
        // `DictationLanguage.isoCode` is a bare language code ("nl", not
        // "nl_NL") — handing a `Locale(identifier:)` built directly from it
        // to `DictationTranscriber` reproducibly fails with
        // `SFSpeechErrorDomain` code 5, "No common audio format among
        // modules". `supportedLocale(equivalentTo:)` resolves any
        // locale — bare or region-qualified — to a real, region-qualified
        // one `DictationTranscriber` actually supports (e.g. "en" → "en_US",
        // "fr" → "fr_CA"); falling back to the unresolved locale only if
        // resolution itself returns `nil` (a language with no real Apple
        // Speech support at all — vanishingly rare, and still better than
        // silently substituting a different language the user didn't pick).
        let requestedLocale = language.isoCode.map { Locale(identifier: $0) } ?? Locale.current
        let locale = await DictationTranscriber.supportedLocale(equivalentTo: requestedLocale) ?? requestedLocale
        let transcriber = if includeWordConfidence {
            DictationTranscriber(
                locale: locale,
                contentHints: [.shortForm],
                transcriptionOptions: [.punctuation],
                reportingOptions: [],
                attributeOptions: [.audioTimeRange, .transcriptionConfidence]
            )
        } else {
            DictationTranscriber(locale: locale, preset: .shortDictation)
        }

        if !installAssets, await AssetInventory.status(forModules: [transcriber]) != .installed {
            throw TranscriptionError.notReady
        }
        if installAssets, let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Self.writeCAFFile(samples: samples, to: fileURL)
        let audioFile = try AVAudioFile(forReading: fileURL)

        // Volatile results aren't requested, so every delivered result is final
        // — `isFinal` itself reads false here because the finalization time
        // stays zero. A result can describe a whole stretch of audio, and a
        // long recording may deliver several, so they accumulate.
        let resultsTask = Task {
            var assembler = PhraseAssembler()
            for try await result in transcriber.results {
                assembler.apply(
                    range: result.range, isFinal: true, text: String(result.text.characters),
                    timings: includeWordConfidence ? Self.tokenTimings(from: result) : nil
                )
            }
            return (assembler.text, assembler.tokenTimings)
        }
        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms.map(\.text)]
        }
        do {
            _ = try await SpeechAnalyzer(
                inputAudioFile: audioFile, modules: [transcriber], analysisContext: context, finishAfterFile: true
            )
        } catch {
            resultsTask.cancel()
            throw error
        }
        let (text, timings) = try await resultsTask.value
        return Transcript(text: text, tokenTimings: timings)
    }

    /// One `TokenTiming` per `AttributedString` run — `tokenId` has no real
    /// meaning for this engine (it has no token vocabulary concept exposed
    /// here), so it's always `0`; only `token`/timing/`confidence` matter.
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

    /// Always `nil` — there is no directory EchoNode itself manages; the
    /// model is an OS-level shared asset (`AssetInventory`), not a file
    /// this app downloaded. Distinct from the other engines' "`nil` when
    /// not yet known" — here it's "not applicable," full stop.
    var modelDirectory: URL? {
        nil
    }

    /// A documented no-op, not a shortcut: unlike Parakeet/Whisper/Nemotron,
    /// there is no EchoNode-owned directory to delete, and the `Speech`
    /// framework exposes no "uninstall this locale" API — only
    /// `AssetInventory.release(reservedLocale:)`, which releases a
    /// *reservation* (a cheap, resumable hint), not the underlying asset,
    /// and this engine never reserves one in the first place (see the type's
    /// doc comment on why `prepare()` stays a no-op). Deleting a macOS-
    /// managed model out from under the system's own dictation/Siri would
    /// be actively wrong, not just unimplemented.
    func removeDownload(knownDirectory: URL?) async throws {}

    /// Writes 16 kHz mono Float32 samples (every engine's shared input
    /// format) to a temporary CAF file `AVAudioFile` can both write and
    /// immediately read back — the input path for `SpeechAnalyzer` (see
    /// `transcribe`).
    private nonisolated static func writeCAFFile(samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: AudioTapProcessor.targetSampleRate, channels: 1, interleaved: false
        ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channel = buffer.floatChannelData?[0]
        else {
            throw TranscriptionError.notReady
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        // A single contiguous Float32 copy — a per-sample loop would take
        // 19.2M iterations for a 20-minute recording.
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: source.count)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
