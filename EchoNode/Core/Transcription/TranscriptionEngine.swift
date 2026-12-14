import FluidAudio
import Foundation

/// A finished transcript from an ASR backend.
nonisolated struct Transcript {
    let text: String
    /// ISO 639-1 code the engine itself detected, when it auto-detects and
    /// reports one back (WhisperKit does; Parakeet/FluidAudio doesn't expose
    /// this, so it's always `nil` for that engine). Used to tell the AI
    /// polish step what language to preserve when the user didn't pick one
    /// explicitly — without this, a model asked to "detect and preserve the
    /// language itself" is measurably less reliable, especially for
    /// non-English questions.
    var detectedLanguageCode: String?
    /// Per-token timing from the ASR backend, when it reports it — Parakeet
    /// and Nemotron both do; WhisperKit's own vocabulary mechanism doesn't
    /// need it. `nil` when the engine doesn't
    /// supply it. Used for CTC rescoring, confidence highlighting, uncertainty
    /// prompts and Meeting Notes word alignment. The deterministic cleanup
    /// pipeline and AI polish do not consume timings.
    var tokenTimings: [TokenTiming]?
    /// The streaming backend already applied acoustic vocabulary rescoring.
    var vocabularyApplied = false
}

/// A plain, `Sendable` snapshot of a `VocabularyTerm` for crossing
/// into the actor-isolated transcription engines — `VocabularyTerm` itself
/// is a SwiftData `@Model` (MainActor-bound, not `Sendable`), the same
/// reason `PhraseReplacement` exists as `DictionaryEntry`/`VoiceSnippet`'s
/// plain counterpart. `VocabularyStore.allTerms()` does the conversion.
nonisolated struct VocabularyBoostTerm: Sendable, Equatable {
    let text: String
    let aliases: [String]
}

nonisolated enum TranscriptionError: Error, LocalizedError {
    /// `transcribe` was called before `prepare()` succeeded.
    case notReady

    /// A friendly fallback in case `.notReady` is ever surfaced directly to
    /// `CaptureOutcome.failed`/`CommandOutcome.failed` (it shouldn't be, in
    /// the normal case — `ModelManager.prepare` is meant to be checked
    /// first) rather than a raw "EchoNode.TranscriptionError error 0."
    /// reaching the user.
    var errorDescription: String? {
        switch self {
        case .notReady:
            String(localized: "Speech recognition isn't ready yet. Try again in a moment.")
        }
    }
}

/// An engine's model download failed. Wraps SDK errors that don't expose their
/// cause (WhisperKit's Hub client reduces a failed request to a string), so
/// `PrepareFailure` can tell a download failure from a load failure.
nonisolated struct ModelDownloadFailed: Error, LocalizedError {
    let underlying: any Error

    var errorDescription: String? {
        underlying.localizedDescription
    }
}

/// Abstracts the ASR backend so Parakeet and Whisper are
/// swappable and the pipeline is testable without a CoreML model.
nonisolated protocol TranscriptionEngine: Sendable {
    /// Downloads (if needed) and loads the model. Safe to call repeatedly —
    /// implementations no-op once ready. `progress` reports 0...1 for the
    /// Models settings UI and may be called from any isolation context.
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws

    /// Whether `prepare` has completed successfully.
    var isReady: Bool { get async }

    /// Transcribes 16 kHz mono Float32 samples. `language` of `.auto` lets
    /// the backend auto-detect. `terms` (ASR-level custom vocabulary)
    /// is used differently per backend, or not at all: Apple Speech feeds it
    /// to `contextualStrings`; WhisperKit ignores it for now (see
    /// `WhisperKitTranscriptionEngine.transcribe`); Parakeet and Nemotron
    /// ignore it completely, since their own vocabulary mechanism (CTC
    /// acoustic rescoring, `VocabularyBooster`) runs post-hoc, outside this
    /// call, once the caller also has the complete audio and token timings.
    /// No vocabulary terms is the common case, handled by the no-`terms`
    /// convenience overload below (protocol requirements can't carry default
    /// argument values).
    ///
    /// `includeWordConfidence` (Settings → Dictation) asks the
    /// backend to populate `Transcript.tokenTimings`' `confidence` field when
    /// that isn't already free: Whisper sets `DecodingOptions.wordTimestamps`
    /// only when this is `true` (a small extra decode cost, measured as
    /// within noise but not nothing, so it stays opt-in); Apple Speech requests
    /// `ResultAttributeOption.transcriptionConfidence` only when `true`, for
    /// the same reason. Parakeet and Nemotron ignore this parameter — their
    /// own vocabulary-boosting mechanism already needs token timings, so they
    /// compute `confidence` unconditionally regardless of this flag.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript

    /// The real on-disk directory the downloaded model's files live in, if
    /// currently known — distinct from wherever `prepare()` was *told* to
    /// download to, since some backends (WhisperKit) resolve their actual
    /// folder name dynamically. `nil` when not knowable; see each
    /// implementation's doc comment. `ModelManager` persists this after
    /// every successful `prepare()` so `removeDownload(knownDirectory:)`
    /// still has it after a relaunch that never calls `prepare()` again.
    var modelDirectory: URL? { get async }

    /// Whether any of this engine's downloaded files are on disk, complete or
    /// not — i.e. whether `removeDownload` would delete something.
    var hasModelFilesOnDisk: Bool { get async }

    /// The same check, with the directory `ModelManager` persisted. Engines
    /// that resolve their own paths can ignore it; Whisper needs it to answer
    /// for the exact targets a removal would delete after a relaunch.
    func hasModelFilesOnDisk(knownDirectory: URL?) async -> Bool

    /// Deletes the downloaded model's files from disk ("Remove Download",
    /// Settings → Speech Engine) and resets in-memory state so `isReady`
    /// becomes false again. `knownDirectory` is `ModelManager`'s persisted
    /// value (see `modelDirectory`) — implementations that can always
    /// derive their own real path ignore it; implementations that can't
    /// fall back to it, and no-op (never guess) if it's also `nil`.
    func removeDownload(knownDirectory: URL?) async throws

    /// Releases the loaded model from memory while leaving its downloaded
    /// files alone, so `isReady` becomes false and a later `prepare` reloads
    /// from disk. Only `ModelManager` calls this, and only when no
    /// transcription, session or `prepare` is using the engine. Engines
    /// with nothing resident to free keep the no-op default below.
    func unload() async
}

nonisolated extension TranscriptionEngine {
    func unload() async {}

    /// Engines with nothing of their own to download keep this.
    var hasModelFilesOnDisk: Bool {
        get async { false }
    }

    func hasModelFilesOnDisk(knownDirectory: URL?) async -> Bool {
        await hasModelFilesOnDisk
    }

    /// Convenience overload for the common case of no vocabulary terms and no
    /// confidence data.
    func transcribe(_ samples: [Float], language: DictationLanguage) async throws -> Transcript {
        try await transcribe(samples, language: language, terms: [], includeWordConfidence: false)
    }

    /// Convenience overload for a caller that wants confidence data but has
    /// no vocabulary terms in play (e.g. `FileTranscriptionCoordinator`).
    func transcribe(_ samples: [Float], language: DictationLanguage, includeWordConfidence: Bool) async throws -> Transcript {
        try await transcribe(samples, language: language, terms: [], includeWordConfidence: includeWordConfidence)
    }
}
