import FluidAudio
import Foundation

/// Live streaming transcription (opt-in — Parakeet is the default):
/// Nemotron 3.5 Multilingual via FluidAudio, chosen over FluidAudio's
/// sliding-window pseudo-streamer, which duplicated sentences on every
/// end-of-stream flush.
///
/// Conforms to `TranscriptionEngine` (a `beginSession`/`appendSamples`/
/// `finishSession` round trip in one call) purely so `ModelManager`'s
/// prepare/download/status/removeDownload machinery — shared with
/// Parakeet and Whisper — works uniformly across all the engines with no
/// special-casing. `StreamingDictationController` talks to the
/// streaming-specific methods directly for live dictation, bypassing
/// `ModelManager.transcribe(...)` entirely.
actor NemotronStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    /// The chunk-latency tier: 1120ms is the tier tested clean. FluidAudio
    /// also ships 560ms (punctuation degrades on long sessions, per
    /// FluidAudio's own docs) and 2240ms (higher latency, no clear upside
    /// for dictation).
    private nonisolated static let chunkMs = 1120

    /// Feeding real speech starting at sample 0 of a session can make the
    /// manager's decode drop the first spoken word (and, less predictably,
    /// several words) entirely — a defect inside FluidAudio's chunked decode
    /// at this chunk tier, reproduced with `say`-generated audio. A silence
    /// sweep (0–400ms, in 50ms steps, English and Dutch utterances) showed
    /// "more silence is always safer" does not hold — some intermediate
    /// durations (e.g. 50/150ms on the Dutch case) corrupted far more of the
    /// sentence than no padding at all — but 350ms was the one value clean
    /// across every utterance tested (synthetic speech only, not a real
    /// microphone). Priming the session with a fixed silence buffer before
    /// any real audio arrives is therefore a small, cheap mitigation. Real
    /// hold-to-talk usage already has a human reaction-time gap between
    /// pressing the hotkey and speaking; this priming makes the protection
    /// unconditional.
    private nonisolated static let leadingSilenceMs = 350

    typealias BackendLoader = @Sendable (@escaping @Sendable (Double) -> Void) async throws -> StreamingNemotronMultilingualAsrManager
    private let loadBackend: BackendLoader?
    private var loadGeneration = LoadGeneration()
    private let cachedModelsDirectory: URL?

    init(cachedModelsDirectory: URL? = nil, loadBackend: BackendLoader? = nil) {
        self.loadBackend = loadBackend
        self.cachedModelsDirectory = cachedModelsDirectory
    }

    private var manager: StreamingNemotronMultilingualAsrManager?

    /// Real samples appended this session, *not* counting `beginSession`'s own
    /// leading-silence primer. Reset per session, checked in
    /// `finishSession()` — see that method's doc comment.
    private var appendedSampleCount = 0

    /// Below this, an empty result is unremarkable (a brief accidental tap,
    /// well under a real utterance) — not worth a diagnostic log. Chosen
    /// generously above `SpeechTrimming.minimumTranscribableSamples` (0.3s)
    /// specifically so this only fires on recordings long enough that
    /// genuine silence is implausible.
    private nonisolated static let plausibleSpeechSampleCount = Int(1.0 * AudioTapProcessor.targetSampleRate)

    #if DEBUG
        var backendIdentity: ObjectIdentifier? {
            manager.map(ObjectIdentifier.init)
        }
    #endif

    var isReady: Bool {
        manager != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard manager == nil else { return }
        let token = try loadGeneration.begin()
        let candidate = if let loadBackend {
            try await loadBackend(progress)
        } else {
            try await loadDefaultBackend(progress: progress)
        }
        do {
            try loadGeneration.check(token)
        } catch {
            await candidate.cleanup()
            throw error
        }
        manager = candidate
    }

    private func loadDefaultBackend(progress: @escaping @Sendable (Double) -> Void) async throws
        -> StreamingNemotronMultilingualAsrManager {
        Log.asr.info("Loading Nemotron 3.5 Streaming Multilingual model")
        // "auto" at prepare-time only decides which model *ship* downloads
        // (routes to the full-vocab "multilingual" ship, used for every
        // language this app offers rather than routing English to the
        // smaller "latin" ship); the actual per-dictation language is set
        // later via `beginSession(language:)`.
        let shared: SharedNemotronMultilingualModels = if let cachedModelsDirectory {
            try await StreamingNemotronMultilingualAsrManager.preloadShared(from: cachedModelsDirectory)
        } else {
            try await StreamingNemotronMultilingualAsrManager.downloadAndPreloadShared(
                languageCode: "auto",
                chunkMs: Self.chunkMs,
                to: Self.modelsRoot
            ) { downloadProgress in
                progress(downloadProgress.fractionCompleted)
            }
        }
        let manager = StreamingNemotronMultilingualAsrManager()
        try await manager.loadFromShared(shared)
        return manager
    }

    /// Begins a fresh streaming session for one dictation. Must be called
    /// before `appendSamples`/`finishSession`. `terms`/`includeWordConfidence`
    /// are part of `StreamingTranscriptionEngine`'s shared signature but
    /// ignored here — Nemotron's own vocabulary boosting runs post-hoc via
    /// `VocabularyBooster` and `finishSession` always computes token timings
    /// regardless of any flag, matching the `transcribe(...)` conformance
    /// below.
    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm] = [], includeWordConfidence: Bool = false) async throws {
        guard let manager else { throw TranscriptionError.notReady }
        appendedSampleCount = 0
        // Bare ISO 639-1 codes ("nl", "en", ...) resolve directly against
        // the model's own prompt dictionary (metadata.json), no mapping table
        // needed. `nil` (DictationLanguage.auto) falls back to the model's
        // own auto-detect prompt.
        await manager.setLanguage(language.isoCode)
        await manager.reset()
        // Prime the session with silence before any real audio arrives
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
    /// crossing an actor boundary.
    func appendSamples(_ samples: [Float]) async throws {
        guard let manager else { throw TranscriptionError.notReady }
        appendedSampleCount += samples.count
        _ = try await manager.process(samples: samples)
    }

    /// Ends the session and returns the final transcript, including the
    /// language Nemotron itself detected (the AI polish step's language
    /// signal). Captures token timings via `finishWithTokenTimings()` for
    /// post-hoc vocabulary rescoring. `text` is passed through
    /// `NemotronArtifactFilter` first, to drop a leaked `<unk>` token
    /// FluidAudio's own tokenizer doesn't strip, unlike the `<xx-XX>`
    /// language tags it does.
    ///
    /// Certain audio (seen with one synthesized voice, not a language-support
    /// gap) makes Nemotron's decode return completely empty text even though
    /// real speech was present — indistinguishable from the user genuinely
    /// saying nothing, which the streaming path accepts as equivalent (see
    /// `DictationOutcomeBuilder.streamingOutcome`'s doc comment). The cause
    /// is not understood well enough to auto-recover (a blind cross-engine
    /// retry on every empty result would also fire on ordinary
    /// silence-after-accidental-tap dictations), so this logs a diagnostic
    /// instead: only when the session processed enough real audio that
    /// silence is implausible, so a pattern of these in the log is a signal,
    /// not noise.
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
    /// uniformly; the real (live) dictation path never calls this, it drives
    /// `beginSession`/`appendSamples`/`finishSession` directly instead.
    /// `terms` is ignored — same reasoning as `ParakeetTranscriptionEngine`'s
    /// conformance: Nemotron's own vocabulary boosting runs post-hoc via
    /// `VocabularyBooster`, outside this call. `includeWordConfidence` is
    /// also ignored — `finishSession()` always calls
    /// `finishWithTokenTimings()`, so `confidence` is populated regardless.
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
        actualModelDirectory
    }

    var hasModelFilesOnDisk: Bool {
        FileManager.default.fileExists(atPath: actualModelDirectory.path)
    }

    func unload() async {
        loadGeneration.invalidate()
        let abandoned = manager
        manager = nil
        await abandoned?.cleanup()
    }

    /// Deletes the downloaded model files and resets in-memory state so
    /// `isReady` becomes false again.
    func removeDownload(knownDirectory _: URL?) async throws {
        loadGeneration.invalidate()
        manager = nil
        let directory = actualModelDirectory
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// `~/Library/Application Support/EchoNode/Models` — the same root
    /// every other EchoNode-managed model (Parakeet, Whisper, Silero VAD)
    /// downloads into (see `ModelStorage`'s doc comment: "a user only has
    /// one folder to check disk usage or clear"). Passed as `to:` so
    /// Nemotron's files land there too, instead of FluidAudio's own default
    /// cache root (`~/Library/Application Support/FluidAudio/Models`).
    private nonisolated static var modelsRoot: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Where `downloadAndPreloadShared`/`downloadVariant` actually write
    /// files: `modelsRoot` + the repo's own folder name + `<language
    /// ship>/<chunkMs>ms` (`StreamingNemotronMultilingualAsrManager
    /// .languageDirectory(for:)`/`downloadVariant`, replicated here since
    /// those are internal, not public API). "multilingual" because `prepare()` always
    /// requests `languageCode: "auto"`, which `languageDirectory(for:)`
    /// routes to the full-vocab ship (see `prepare()`'s comment).
    private nonisolated var actualModelDirectory: URL {
        cachedModelsDirectory ?? Self.modelsRoot
            .appendingPathComponent(Repo.nemotronMultilingual.folderName)
            .appendingPathComponent("multilingual")
            .appendingPathComponent("\(Self.chunkMs)ms")
    }
}
