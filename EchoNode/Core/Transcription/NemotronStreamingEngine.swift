import FluidAudio
import Foundation

/// Live streaming transcription (v1.2, opt-in — Parakeet stays the default):
/// Nemotron 3.5 Multilingual via FluidAudio, chosen over FluidAudio's
/// sliding-window pseudo-streamer after a real empirical spike showed the
/// sliding-window path duplicating sentences on every end-of-stream flush.
/// See `docs/RESEARCH.md`'s v1.2 entry for the full comparison.
///
/// Conforms to `TranscriptionEngine` (a `beginSession`/`appendSamples`/
/// `finishSession` round trip in one call) purely so `ModelManager`'s
/// existing prepare/download/status/removeDownload machinery — shared with
/// Parakeet and Whisper, unchanged since v1.1.0 — works uniformly across
/// all three engines with no special-casing. `DictationCoordinator` talks
/// to the streaming-specific methods directly for live dictation, bypassing
/// `ModelManager.transcribe(...)` entirely.
actor NemotronStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    /// The chunk-latency tier: 1120ms was the tier tested (and confirmed
    /// clean) during v1.2 research. FluidAudio also ships 560ms (punctuation
    /// degrades on long sessions, per FluidAudio's own docs) and 2240ms
    /// (higher latency, no clear upside for a dictation use case).
    private nonisolated static let chunkMs = 1120

    /// M26 research finding: feeding real speech starting at sample 0 of a
    /// session can make the manager's decode drop the first spoken word (and,
    /// less predictably, several words) entirely — reproduced with `say`-
    /// generated audio fed through the real `StreamingNemotronMultilingualAsrManager`
    /// at this exact chunk tier. A silence sweep (0–400ms, in 50ms steps,
    /// across English and Dutch test utterances) found this isn't a "more
    /// silence is always safer" effect — some intermediate durations (e.g.
    /// 50/150ms on the Dutch case) corrupted far more of the sentence than
    /// no padding at all — but 350ms was the one value clean across every
    /// utterance tested, so priming the session with a fixed silence buffer
    /// before any real audio arrives is a small, cheap, evidence-backed
    /// mitigation for a defect that otherwise lives entirely inside
    /// FluidAudio's chunked decode, not in this app's own wiring. Real
    /// hold-to-talk usage already has a human reaction-time gap between
    /// pressing the hotkey and speaking, which likely explains why this was
    /// reported as rarely occurring in practice — this priming makes that
    /// protection unconditional instead of a lucky side effect of typing
    /// speed. See `docs/RESEARCH.md`'s M26 entry for the full sweep data;
    /// still only verified against synthetic speech, not a real microphone.
    private nonisolated static let leadingSilenceMs = 350

    private var manager: StreamingNemotronMultilingualAsrManager?

    /// M44 fix — real samples appended this session, *not* counting
    /// `beginSession`'s own leading-silence primer. Reset per session,
    /// checked in `finishSession()` — see that method's doc comment.
    private var appendedSampleCount = 0

    /// Below this, an empty result is unremarkable (a brief accidental tap,
    /// well under a real utterance) — not worth a diagnostic log. Chosen
    /// generously above `SpeechTrimming.minimumTranscribableSamples` (0.3s)
    /// specifically so this only fires on recordings long enough that
    /// genuine silence is implausible.
    private nonisolated static let plausibleSpeechSampleCount = Int(1.0 * AudioTapProcessor.targetSampleRate)

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard manager == nil else { return }
        Log.asr.info("Loading Nemotron 3.5 Streaming Multilingual model")
        // "auto" at prepare-time only decides which model *ship* downloads
        // (routes to the full-vocab "multilingual" ship, same one used for
        // every language this app offers — see the research doc for why a
        // single ship beats routing English to the smaller "latin" ship);
        // the actual per-dictation language is set later via
        // `beginSession(language:)`.
        let shared = try await StreamingNemotronMultilingualAsrManager.downloadAndPreloadShared(
            languageCode: "auto",
            chunkMs: Self.chunkMs,
            to: Self.modelsRoot
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        let manager = StreamingNemotronMultilingualAsrManager()
        try await manager.loadFromShared(shared)
        self.manager = manager
    }

    /// Begins a fresh streaming session for one dictation. Must be called
    /// before `appendSamples`/`finishSession`. `terms`/`includeWordConfidence`
    /// are part of `StreamingTranscriptionEngine`'s shared signature but
    /// ignored here — Nemotron's own vocabulary boosting runs post-hoc via
    /// `VocabularyBooster` (M22) and `finishSession` already always computes
    /// token timings regardless of any flag, matching this type's existing
    /// `transcribe(...)` conformance below.
    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm] = [], includeWordConfidence: Bool = false) async throws {
        guard let manager else { throw TranscriptionError.notReady }
        appendedSampleCount = 0
        // Bare ISO 639-1 codes ("nl", "en", ...) resolve directly against
        // the model's own prompt dictionary — confirmed by reading the real
        // downloaded metadata.json during research, no mapping table needed.
        // `nil` (DictationLanguage.auto) already falls back to the model's
        // own auto-detect prompt.
        await manager.setLanguage(language.isoCode)
        await manager.reset()
        // M26: prime the session with silence before any real audio arrives
        // — see `leadingSilenceMs`'s doc comment for why. Well within one
        // `chunkMs` (1120ms), so this adds no extra encode/decode chunk, only
        // buffered samples ahead of the first real one.
        let silenceSampleCount = Int(Double(Self.leadingSilenceMs) / 1000 * AudioTapProcessor.targetSampleRate)
        _ = try await manager.process(samples: [Float](repeating: 0, count: silenceSampleCount))
    }

    /// Feeds one chunk of 16 kHz mono Float32 samples — safe to call
    /// repeatedly as audio arrives live, or once with a whole buffer.
    /// Never `AVAudioPCMBuffer`: `[Float]` is a plain value type, sidestepping
    /// the Swift 6 sending-checker issue a class-typed buffer runs into when
    /// crossing an actor boundary (see the research doc's engineering note).
    func appendSamples(_ samples: [Float]) async throws {
        guard let manager else { throw TranscriptionError.notReady }
        appendedSampleCount += samples.count
        _ = try await manager.process(samples: samples)
    }

    /// Ends the session and returns the final transcript, including the
    /// language Nemotron itself detected — this is what closes the
    /// long-standing "Parakeet + Auto-detect gives AI polish no language
    /// signal" gap, independent of anything else in this file. Also captures
    /// token timings (M22) via `finishWithTokenTimings()` rather than the
    /// plain `finish()` this used before — needed for post-hoc vocabulary
    /// rescoring; harmless to always fetch since it's the same call, just a
    /// richer return type. `text` is passed through `NemotronArtifactFilter`
    /// (M37) first — a real, reproduced leaked `<unk>` token FluidAudio's own
    /// tokenizer doesn't strip, unlike the `<xx-XX>` language tags it does.
    ///
    /// M44 fix — a real, reproduced failure mode (`docs/M44-VALIDATION-REPORT.md`'s
    /// "Remediation" §C): this session's own gauntlet found specific
    /// synthesized-voice audio (isolated to one voice's acoustic
    /// characteristics, not a language-support gap) makes Nemotron's decode
    /// return completely empty text even though real speech was present —
    /// silently indistinguishable from the user genuinely saying nothing,
    /// which the streaming path always accepted as equivalent (see
    /// `DictationOutcomeBuilder.streamingOutcome`'s own doc comment). Root
    /// cause isn't understood well enough yet to safely auto-recover (a
    /// blind cross-engine retry on every empty result would also fire on
    /// completely ordinary silence-after-accidental-tap dictations) — this
    /// logs a real, actionable diagnostic instead: only when the session
    /// processed enough real audio that silence is implausible, so a
    /// pattern of these in the log is a genuine signal, not noise.
    func finishSession() async throws -> Transcript {
        guard let manager else { throw TranscriptionError.notReady }
        let (text, timings) = try await manager.finishWithTokenTimings()
        let detected = await manager.detectedLanguage()
        let filtered = NemotronArtifactFilter.stripLeakedTokens(text)
        if filtered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           appendedSampleCount >= Self.plausibleSpeechSampleCount {
            let seconds = Double(appendedSampleCount) / AudioTapProcessor.targetSampleRate
            Log.asr.warning(
                """
                Nemotron returned empty text after \(seconds, format: .fixed(precision: 1), privacy: .public)s of audio — \
                likely a real decode failure, not silence (see docs/M44-VALIDATION-REPORT.md Remediation §C)
                """
            )
        }
        return Transcript(
            text: filtered,
            detectedLanguageCode: detected, tokenTimings: timings
        )
    }

    /// Registers a callback for live partial-text updates during an active
    /// session. `DictationCoordinator` wires this to `AppState.liveTranscript`.
    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        guard let manager else { return }
        await manager.setPartialCallback(callback)
    }

    /// Convenience, feed-then-finish fallback satisfying `TranscriptionEngine`
    /// — exists only so `ModelManager`'s generic engine dictionary works
    /// uniformly; `DictationCoordinator`'s real (live) dictation path never
    /// calls this, it drives `beginSession`/`appendSamples`/`finishSession`
    /// directly instead. `terms` is ignored — same reasoning as
    /// `ParakeetTranscriptionEngine`'s conformance: Nemotron's own
    /// vocabulary boosting (M22) runs post-hoc via `VocabularyBooster`,
    /// outside this call. `includeWordConfidence` is also ignored —
    /// `finishSession()` already always calls `finishWithTokenTimings()`,
    /// so `confidence` is populated regardless of M34's toggle.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        try await beginSession(language: language)
        try await appendSamples(samples)
        return try await finishSession()
    }

    /// Always knowable — computed purely from public FluidAudio API, no
    /// captured runtime state needed, matching `ParakeetTranscriptionEngine
    /// .actualModelDirectory`'s pattern. Ignores `knownDirectory` (the
    /// persisted fallback engines that *can't* self-derive their path need).
    var modelDirectory: URL? {
        Self.actualModelDirectory
    }

    var hasModelFilesOnDisk: Bool {
        FileManager.default.fileExists(atPath: Self.actualModelDirectory.path)
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }

    /// Deletes the downloaded model files and resets in-memory state so
    /// `isReady` becomes false again.
    func removeDownload(knownDirectory _: URL?) async throws {
        manager = nil
        let directory = Self.actualModelDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// `~/Library/Application Support/EchoNode/Models` — the same root
    /// every other EchoNode-managed model (Parakeet, Whisper, Silero VAD)
    /// downloads into (see `ModelStorage`'s doc comment: "a user only has
    /// one folder to check disk usage or clear"). Passed as `to:` so
    /// Nemotron's files land there too, instead of FluidAudio's own default
    /// cache root (`~/Library/Application Support/FluidAudio/Models`) —
    /// which is where the *research spike* left its files, since the spike
    /// was a standalone tool with no reason to match EchoNode's layout.
    private nonisolated static var modelsRoot: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Where `downloadAndPreloadShared`/`downloadVariant` actually write
    /// files: `modelsRoot` + the repo's own folder name + `<language
    /// ship>/<chunkMs>ms` (`StreamingNemotronMultilingualAsrManager
    /// .languageDirectory(for:)`/`downloadVariant`, read directly from the
    /// FluidAudio source during research — replicated here since those are
    /// internal, not public API). "multilingual" because `prepare()` always
    /// requests `languageCode: "auto"`, which `languageDirectory(for:)`
    /// routes to the full-vocab ship (see `prepare()`'s comment).
    private nonisolated static var actualModelDirectory: URL {
        modelsRoot
            .appendingPathComponent(Repo.nemotronMultilingual.folderName)
            .appendingPathComponent("multilingual")
            .appendingPathComponent("\(chunkMs)ms")
    }
}
