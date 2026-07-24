import FluidAudio
import Foundation
import WhisperKit

/// The multilingual transcription engine option (ADR 0002): Whisper
/// large-v3-turbo via WhisperKit, for languages Parakeet v3 doesn't cover.
///
/// The model (~1.5 GB) downloads lazily on first use into
/// `ModelStorage.appSupportDirectory/Models`, alongside the other backends.
actor WhisperKitTranscriptionEngine: TranscriptionEngine {
    /// Argmax's `large-v3-turbo`, quantized (`_632MB`). **M47 (2026-07-24)**
    /// switched from the full-precision `large-v3-v20240930_turbo` (~1.5 GB)
    /// after verifying via `Tools/ValidationHarness` that this quant produces
    /// byte-identical transcripts at ~40% the disk — same WER, and the
    /// confidence signal (`wordTimestamps`, M34) and vocabulary prompt-tokens
    /// (M22/M38, tokenizer-level) are unchanged because the model output and
    /// bundled tokenizer are identical. See `docs/M47-MODEL-LANDSCAPE.md`.
    private static let modelVariant = "large-v3-v20240930_turbo_632MB"

    private var pipe: WhisperKit?
    /// The real folder `WhisperKit.download` resolved and downloaded into —
    /// captured the moment it's known, since WhisperKit derives this
    /// dynamically (a HuggingFace file-listing search to disambiguate the
    /// variant path) rather than from a static formula the way Parakeet's
    /// folder name can be. Only known once `prepare()` has succeeded at
    /// least once *in this process*; `ModelManager` persists it via
    /// `modelDirectory` so `removeDownload` still has it after a relaunch
    /// that never calls `prepare()` again.
    private var resolvedModelFolder: URL?

    var isReady: Bool {
        pipe != nil
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard pipe == nil else { return }
        Log.asr.info("Loading Whisper large-v3-turbo model")
        let modelFolder = try await WhisperKit.download(
            variant: Self.modelVariant,
            downloadBase: Self.modelDirectory
        ) { downloadProgress in
            progress(downloadProgress.fractionCompleted)
        }
        resolvedModelFolder = modelFolder
        pipe = try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            verbose: false,
            logLevel: .none,
            download: false
        ))
    }

    /// `terms` (M22, "ASR-level custom vocabulary") becomes
    /// `DecodingOptions.promptTokens` — WhisperKit's native decode-time
    /// vocabulary hint, unrelated to the CTC-based acoustic rescoring the
    /// other two engines use post-hoc (see `docs/RESEARCH.md`'s M22
    /// entries for why this engine gets a different, cheaper mechanism: no
    /// second model, no separate pass, reuses the tokenizer already loaded
    /// alongside the model). A soft hint, not a hard match — the same
    /// "probabilistic, not guaranteed" caveat this codebase already applies
    /// to on-device instruction-following elsewhere.
    ///
    /// `includeWordConfidence` (M34) sets `DecodingOptions.wordTimestamps` —
    /// off by default, since it's a real (if measured-small,
    /// `docs/RESEARCH.md`'s M33 third entry) extra decode step this engine
    /// otherwise never needs. When on, each `WordTiming` becomes one
    /// `TokenTiming`; `tokenId` uses the word's first subword token since
    /// `TokenTiming` models one ID per entry and a word can span several —
    /// only `confidence`/timing are meaningful for this feature, not the ID.
    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        guard let pipe else { throw TranscriptionError.notReady }
        var options = DecodingOptions(language: language.isoCode, detectLanguage: language.isoCode == nil)
        options.wordTimestamps = includeWordConfidence
        if !terms.isEmpty, let tokenizer = pipe.tokenizer {
            let promptText = terms.map(\.text).joined(separator: ", ")
            options.promptTokens = tokenizer.encode(text: " " + promptText)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let rawText = results.map(\.text).joined(separator: " ")
        // Defends against Whisper's own repetition-loop hallucination
        // failure mode (docs/RESEARCH.md's M31 entry) — not needed by the
        // other engines' TDT architecture, so this stays local to this
        // engine rather than joining the shared enhancement pipeline.
        let text = WhisperHallucinationFilter.collapseRepetitionLoops(rawText)
        // Only meaningful when auto-detecting — when a language was already
        // specified, `results.first?.language` just echoes it back.
        let detected = language.isoCode == nil ? results.first?.language : nil
        let timings = includeWordConfidence ? Self.tokenTimings(from: results) : nil
        return Transcript(text: text, detectedLanguageCode: detected, tokenTimings: timings)
    }

    private nonisolated static func tokenTimings(from results: [TranscriptionResult]) -> [TokenTiming] {
        results.flatMap(\.segments).compactMap(\.words).flatMap { words in
            words.map { word in
                TokenTiming(
                    token: word.word, tokenId: word.tokens.first ?? -1,
                    startTime: TimeInterval(word.start), endTime: TimeInterval(word.end), confidence: word.probability
                )
            }
        }
    }

    private static var modelDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    }

    /// Only known this process if `prepare()` has already succeeded once —
    /// otherwise `nil`, and `removeDownload` falls back to whatever
    /// `ModelManager` last persisted (see the protocol's doc comment).
    var modelDirectory: URL? {
        resolvedModelFolder
    }

    /// Deletes the downloaded model's files and resets in-memory state so
    /// `isReady` becomes false again. `resolvedModelFolder` (this process)
    /// takes priority; falls back to `knownDirectory` (persisted from a
    /// prior process) only when this process never resolved its own — and
    /// no-ops rather than guessing if neither is known, since a wrong path
    /// could delete something that isn't actually this model's files.
    func removeDownload(knownDirectory: URL?) async throws {
        pipe = nil
        guard let directory = resolvedModelFolder ?? knownDirectory else { return }
        resolvedModelFolder = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
