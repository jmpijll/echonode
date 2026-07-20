import AVFoundation
import FluidAudio
import Speech

/// Apple's on-device `DictationTranscriber` (macOS 26, M23) — a third,
/// zero-setup engine tier, built into the OS rather than downloaded and
/// managed by EchoNode the way Parakeet/Whisper/Nemotron are.
///
/// **Not `SpeechTranscriber`, on purpose.** Apple's `Speech` framework ships
/// two ASR modules; `SpeechTranscriber` is the one every public source
/// (Apple's own WWDC talk, third-party benchmarks) discusses, but it has no
/// Dutch support at all — confirmed empirically against the real macOS 26.5.2
/// SDK, not assumed from docs (a web search claiming otherwise was wrong).
/// `DictationTranscriber` supports 54 locales including `nl_NL`/`nl_BE`, and
/// its presets/content hints (`.shortDictation`, `.farField`) are tuned for
/// exactly this app's use case. See `docs/RESEARCH.md`'s M23 entry.
///
/// **A real architectural difference from the other three engines**: Parakeet/
/// Whisper/Nemotron each load ONE model that covers many languages via a
/// per-call language hint. `DictationTranscriber` is bound to a single
/// `Locale` at construction — there is no auto-detect and no "one instance,
/// many languages." So unlike the others, `prepare()` here does *not* try to
/// warm up a specific language (it would have to guess which one, since this
/// type has no access to `SettingsStore`) — `isReady` is simply always
/// `true`, matching the roadmap's own "works instantly, no setup" framing.
/// The real per-locale asset check/download happens lazily inside
/// `transcribe(_:language:terms:)`, the first time that specific locale is
/// actually requested — the same "first dictation may take a little longer"
/// trade-off the Models tab's footer text already tells users about.
actor AppleSpeechTranscriptionEngine: TranscriptionEngine {
    /// No engine-wide load state — see the type's doc comment.
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
    }

    /// `terms` (M38) feeds `AnalysisContext.contextualStrings` — a real,
    /// tested-live API (`docs/RESEARCH.md`'s M33 entry): passing a term's
    /// canonical spelling as a contextual hint fixed 1 of 3 real mangled
    /// terms in a live test ("fluid audio" → "FluidAudio"), but did not
    /// recover the other two. Same "probabilistic, not guaranteed" ceiling
    /// every other on-device biasing mechanism in this codebase already
    /// carries — a real, low-risk improvement over nothing at all, not a
    /// full parity closer with Parakeet/Nemotron's acoustic CTC rescoring.
    /// Only `text` is passed, not `aliases` — aliases are known-*wrong*
    /// variants the user wants corrected away from, not a hint for what the
    /// model should produce. Already only non-empty when M22's vocabulary-
    /// boosting toggle is on (`DictationOutcomeBuilder`'s existing gate), so
    /// no separate opt-in is needed here.
    ///
    /// Audio is written to a temporary file and fed via `SpeechAnalyzer
    /// (inputAudioFile:...)`, not the raw-buffer `inputSequence:`
    /// initializer — a real spike (see `docs/RESEARCH.md`'s M23 entry)
    /// confirmed the file-based path reliably drains and finishes on its
    /// own (`finishAfterFile: true`); the buffer-sequence path was never
    /// verified to terminate the same way and risks the results task
    /// hanging forever.
    ///
    /// `includeWordConfidence` (M34) switches `DictationTranscriber` from
    /// the opaque `.shortDictation` preset to the explicit initializer, so
    /// `attributeOptions` can request `.transcriptionConfidence`/
    /// `.audioTimeRange` — off by default since it's a real, if small, extra
    /// cost, matching Whisper's `wordTimestamps` gating above. The explicit
    /// initializer's `contentHints`/`transcriptionOptions` here
    /// (`.shortForm`/`.punctuation`) were confirmed live to produce
    /// identical transcripts to `.shortDictation` on real test audio
    /// (`docs/RESEARCH.md`'s M33 third entry) — `.shortDictation` itself
    /// stays the default path when confidence isn't requested, so this
    /// reconstruction only ever applies alongside the new behavior it's
    /// needed for, never replacing already-trusted default behavior.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        // No auto-detect exists in this framework at all (a real API gap,
        // not an oversight) — `.auto` falls back to the system locale, the
        // same "resolve to something sensible, never guess wrong" instinct
        // `VocabularyBooster` uses elsewhere.
        //
        // M38.1 fix: `DictationLanguage.isoCode` is a bare language code
        // ("nl", not "nl_NL") — constructing `Locale(identifier:)` directly
        // from it and handing that straight to `DictationTranscriber`
        // reproducibly fails with `SFSpeechErrorDomain` code 5, "No common
        // audio format among modules" (confirmed live, both Dutch and
        // English, both file transcription and a standalone script calling
        // the identical API). `supportedLocale(equivalentTo:)` resolves any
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

        if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Self.writeCAFFile(samples: samples, to: fileURL)
        let audioFile = try AVAudioFile(forReading: fileURL)

        // Mirrors the real, empirically-found gotcha (docs/RESEARCH.md's
        // M23 entry): results never report `isFinal` for this preset, and
        // each streamed update is the *whole* current best-guess text, not
        // a delta — so the last update before the stream ends is the
        // answer, not an accumulation of `isFinal` chunks. Same reasoning
        // extends to `tokenTimings` (M34): each update's runs describe that
        // update's whole current text, so only the last update's runs are
        // kept, not accumulated across updates.
        let resultsTask = Task {
            var lastText = ""
            var lastTimings: [TokenTiming]?
            for try await result in transcriber.results {
                lastText = String(result.text.characters)
                lastTimings = includeWordConfidence ? Self.tokenTimings(from: result) : nil
            }
            return (lastText, lastTimings)
        }
        let context = AnalysisContext()
        if !terms.isEmpty {
            context.contextualStrings = [.general: terms.map(\.text)]
        }
        _ = try await SpeechAnalyzer(
            inputAudioFile: audioFile, modules: [transcriber], analysisContext: context, finishAfterFile: true
        )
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
    /// format, ADR 0002) to a temporary CAF file `AVAudioFile` can both
    /// write and immediately read back — the proven-working input path for
    /// `SpeechAnalyzer` (see this type's doc comment).
    private nonisolated static func writeCAFFile(samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: AudioTapProcessor.targetSampleRate, channels: 1, interleaved: false
        ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let channel = buffer.floatChannelData?[0]
        else {
            throw TranscriptionError.notReady
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        // Bulk copy (M25 review fix) — the previous per-sample loop walked
        // every sample individually (19.2M iterations for a 20-minute
        // recording) for what is a single contiguous Float32 copy.
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: source.count)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
