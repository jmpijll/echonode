import AppKit
import Foundation
import Observation

/// One completed file transcription attempt, for user-visible status.
nonisolated enum FileTranscriptionOutcome {
    /// `text` (M30) — the normalized transcript, alongside the sibling
    /// `.txt` file's location — lets the App Intent return real content to
    /// Shortcuts without re-reading the file it just wrote; the menu bar
    /// caller (M17) only ever reads `statusDescription`, so this is additive.
    case completed(sourceFileName: String, savedTo: URL, text: String)
    /// A dictation, Command Mode session, Transform, or another file
    /// transcription is already using the shared ASR engines — never run
    /// concurrently with them, see `FileTranscriptionCoordinator`'s doc
    /// comment for why.
    case busy
    case modelPreparing(progress: Double)
    case failed(String)

    var statusDescription: String {
        switch self {
        case let .completed(sourceFileName, savedTo, _):
            String(localized: "Transcribed \u{201C}\(sourceFileName)\u{201D} — saved to \(savedTo.lastPathComponent).")
        case .busy:
            String(localized: "EchoNode is busy with something else right now — try again in a moment.")
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .failed(message):
            // `message` is a system/engine error description — not translated,
            // and truncated (M11 convention) so it can't blow up the menu row.
            String(localized: "Could not transcribe that file: \(StatusMessageFormatting.truncatedError(message))")
        }
    }
}

/// Conducts file transcription (M17, "lite"): pick an existing audio file
/// from the menu bar, transcribe it with whichever engine/language
/// dictation is currently configured to use, write the result to a sibling
/// `.txt` file next to the source, copy it to the clipboard, and record it
/// to History. No recording and no insertion into any app — the simplest
/// of this app's non-dictation flows (spoken Command Mode, menu-triggered
/// Transforms, and this).
///
/// Gates on `appState.phase == .idle` and transitions through it (the same
/// shared machine dictation/Command Mode/Transforms already use) purely to
/// serialize access to the shared `ModelManager`/engine actors — none of
/// them guard against two logically-different transcriptions running
/// concurrently on the same engine instance, which could otherwise
/// interleave and corrupt per-session decoder state.
@MainActor @Observable final class FileTranscriptionCoordinator {
    private let appState: AppState
    private let settings: SettingsStore
    private let modelManager: ModelManager
    private let history: HistoryStore
    private let vocabulary: VocabularyStore
    private let vocabularyBoosting: VocabularyBoostingModel

    private(set) var lastOutcome: FileTranscriptionOutcome?
    /// See `DictationCoordinator.lastOutcomeSetAt` — same staleness mechanism (M11).
    private var lastOutcomeSetAt: Date?
    private static let outcomeDisplayWindow: TimeInterval = 10 * 60

    var lastOutcomeIsRecent: Bool {
        guard let lastOutcomeSetAt else { return false }
        return Date().timeIntervalSince(lastOutcomeSetAt) < Self.outcomeDisplayWindow
    }

    init(
        appState: AppState, settings: SettingsStore, modelManager: ModelManager, history: HistoryStore,
        vocabulary: VocabularyStore, vocabularyBoosting: VocabularyBoostingModel
    ) {
        self.appState = appState
        self.settings = settings
        self.modelManager = modelManager
        self.history = history
        self.vocabulary = vocabulary
        self.vocabularyBoosting = vocabularyBoosting
    }

    /// Every `lastOutcome` write goes through here so the staleness
    /// timestamp can never drift out of sync with it (M11 convention).
    private func setOutcome(_ outcome: FileTranscriptionOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
    }

    /// `@discardableResult` (M30): the menu bar caller (M17) still fires
    /// this and forgets, reading `lastOutcome` only if/when it wants to
    /// show status — the return value exists for the App Intent, which
    /// needs the outcome (specifically the transcribed text) synchronously,
    /// not via a second, racy read of published state afterward.
    @discardableResult
    func transcribeFile(at url: URL) async -> FileTranscriptionOutcome {
        guard appState.phase == .idle else {
            setOutcome(.busy)
            return .busy
        }
        let engine = settings.transcriptionEngine
        switch modelManager.status[engine] ?? .notDownloaded {
        case .ready:
            break
        case let .downloading(progress):
            setOutcome(.modelPreparing(progress: progress))
            return .modelPreparing(progress: progress)
        case .notDownloaded, .failed:
            Task { await modelManager.prepare(engine) }
            setOutcome(.modelPreparing(progress: 0))
            return .modelPreparing(progress: 0)
        }

        guard appState.transition(to: .transcribingFile) else { return .busy }
        let outcome = await runTranscription(at: url, engine: engine)
        setOutcome(outcome)
        appState.transition(to: .idle)
        return outcome
    }

    private func runTranscription(at url: URL, engine: TranscriptionEngineKind) async -> FileTranscriptionOutcome {
        let decoded: DecodedAudioFile
        do {
            decoded = try AudioFileDecoder.decode(fileURL: url)
        } catch {
            Log.asr.error("File transcription decode failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
        // M44 fix: unlike the live-dictation path (`DictationOutcomeBuilder`),
        // this never applied `SpeechTrimming.minimumTranscribableSamples` —
        // a file shorter than Parakeet's real ~300ms floor reached
        // `AsrManager.transcribe` directly and threw a raw, untranslated
        // `invalidAudioData` error instead of the friendly "no words
        // recognized" message the empty-transcript case already has below.
        // Confirmed via `Tools/ValidationHarness` — see
        // `docs/M44-VALIDATION-REPORT.md`.
        guard decoded.samples.count >= SpeechTrimming.minimumTranscribableSamples else {
            return .failed(String(localized: "No words were recognized in that file."))
        }
        do {
            // M38.1 fix: this previously always transcribed with terms: []
            // (the default), so M22's vocabulary boosting — and M38's
            // Apple Speech contextualStrings — never applied to file
            // transcription for any engine. Same gate as
            // `DictationOutcomeBuilder`'s own `terms` resolution.
            let terms = settings.vocabularyBoostingEnabled ? vocabulary.allTerms() : []
            var transcript = try await modelManager.transcribe(
                decoded.samples, language: settings.dictationLanguage, using: engine,
                terms: terms, includeWordConfidence: settings.confidenceHighlightingEnabled
            )
            transcript = await boosted(transcript, terms: terms, audioSamples: decoded.samples)
            let text = TextNormalizer.normalize(transcript.text)
            guard !text.isEmpty else {
                return .failed(String(localized: "No words were recognized in that file."))
            }
            let destination = Self.destinationURL(for: url)
            try text.write(to: destination, atomically: true, encoding: .utf8)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            history.record(
                text: text, rawText: transcript.text, targetAppBundleID: nil, duration: decoded.duration,
                engine: engine.rawValue, tokenTimings: transcript.tokenTimings
            )
            return .completed(sourceFileName: url.lastPathComponent, savedTo: destination, text: text)
        } catch {
            Log.asr.error("File transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// M22/M38.1: post-hoc acoustic CTC rescoring for Parakeet/Nemotron,
    /// mirroring `DictationOutcomeBuilder.boosted(_:terms:audioSamples:)`
    /// exactly — passing `terms` into `modelManager.transcribe` alone only
    /// helps Whisper's decode-time hint and Apple Speech's contextualStrings
    /// (M38); Parakeet/Nemotron's own vocabulary mechanism runs here,
    /// post-hoc, once the complete audio and token timings are available.
    private func boosted(_ transcript: Transcript, terms: [VocabularyBoostTerm], audioSamples: [Float]) async -> Transcript {
        guard !terms.isEmpty else { return transcript }
        let text = await VocabularyBooster.rescore(
            transcript: transcript.text, tokenTimings: transcript.tokenTimings,
            audioSamples: audioSamples, terms: terms, model: vocabularyBoosting
        )
        return Transcript(text: text, detectedLanguageCode: transcript.detectedLanguageCode, tokenTimings: transcript.tokenTimings)
    }

    /// A sibling `.txt` file next to the source — `foo.mp3` → `foo.txt`. If
    /// that name is already taken by something else, appends a numbered
    /// suffix rather than silently overwriting a file the user didn't ask
    /// to replace.
    private static func destinationURL(for sourceURL: URL) -> URL {
        let base = sourceURL.deletingPathExtension()
        var candidate = base.appendingPathExtension("txt")
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = URL(fileURLWithPath: "\(base.path) (\(suffix)).txt")
            suffix += 1
        }
        return candidate
    }
}
