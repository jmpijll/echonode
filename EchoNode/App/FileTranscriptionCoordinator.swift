import AppKit
import Foundation
import Observation

/// What became of the sibling `.txt` export once the transcript existed.
nonisolated enum FileTranscriptionExport {
    case saved(URL)
    /// The caller asked for no sidecar (an intent input that only exists as
    /// a temporary copy has no meaningful sibling location).
    case skipped
    /// The destination wasn't writable; the transcript is still on the
    /// clipboard and in History.
    case failed
}

/// One completed file transcription attempt, for user-visible status.
nonisolated enum FileTranscriptionOutcome {
    /// `text` — the normalized transcript — lets the App Intent return
    /// real content to Shortcuts without re-reading the sibling file; the
    /// menu bar caller only ever reads `statusDescription`.
    case completed(sourceFileName: String, export: FileTranscriptionExport, text: String)
    /// A dictation, Command Mode session, Transform, or another file
    /// transcription is already using the shared ASR engines — never run
    /// concurrently with them, see `FileTranscriptionCoordinator`'s doc
    /// comment for why.
    case busy
    /// The app has committed to relaunching to install an update; nothing new
    /// starts in the meantime.
    case restartingToUpdate
    case modelPreparing(progress: Double)
    case cancelled
    case failed(String)

    var statusDescription: String {
        switch self {
        case let .completed(sourceFileName, .saved(savedTo), _):
            String(localized: "Transcribed \u{201C}\(sourceFileName)\u{201D} — saved to \(savedTo.lastPathComponent).")
        case let .completed(sourceFileName, .skipped, _):
            String(localized: "Transcribed \u{201C}\(sourceFileName)\u{201D} — copied to the clipboard.")
        case let .completed(sourceFileName, .failed, _):
            String(
                localized:
                "Transcribed \u{201C}\(sourceFileName)\u{201D} — copied to the clipboard, but the text file couldn\u{2019}t be saved."
            )
        case .cancelled:
            String(localized: "File transcription was cancelled.")
        case .busy:
            String(localized: "EchoNode is busy with something else right now — try again in a moment.")
        case .restartingToUpdate:
            String(
                localized: """
                File transcription did not start — EchoNode is restarting to install an update. \
                If it doesn\u{2019}t restart, quit and reopen EchoNode.
                """
            )
        case let .modelPreparing(progress):
            ModelPreparingStatus.message(progress: progress)
        case let .failed(message):
            // `message` is a system/engine error description — not translated.
            String(localized: "Could not transcribe that file: \(message)")
        }
    }
}

/// Conducts file transcription: pick an existing audio file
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
    private let copyToClipboard: @MainActor (String) -> Void

    private(set) var lastOutcome: FileTranscriptionOutcome?
    /// See `DictationCoordinator.lastOutcomeSetAt` — same staleness mechanism.
    private(set) var lastOutcomeSetAt: Date?
    private static let outcomeDisplayWindow: TimeInterval = 10 * 60

    var lastOutcomeIsRecent: Bool {
        guard let lastOutcomeSetAt else { return false }
        return Date().timeIntervalSince(lastOutcomeSetAt) < Self.outcomeDisplayWindow
    }

    init(
        appState: AppState, settings: SettingsStore, modelManager: ModelManager, history: HistoryStore,
        vocabulary: VocabularyStore, vocabularyBoosting: VocabularyBoostingModel,
        copyToClipboard: @escaping @MainActor (String) -> Void = FileTranscriptionCoordinator.copyToGeneralPasteboard
    ) {
        self.appState = appState
        self.settings = settings
        self.modelManager = modelManager
        self.history = history
        self.vocabulary = vocabulary
        self.vocabularyBoosting = vocabularyBoosting
        self.copyToClipboard = copyToClipboard
    }

    static func copyToGeneralPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Every `lastOutcome` write goes through here so the staleness
    /// timestamp can never drift out of sync with it.
    private func setOutcome(_ outcome: FileTranscriptionOutcome) {
        lastOutcome = outcome
        lastOutcomeSetAt = Date()
        Log.app.info("Outcome: \(outcome.statusDescription, privacy: .private)")
    }

    /// `@discardableResult`: the menu bar caller still fires
    /// this and forgets, reading `lastOutcome` only if/when it wants to
    /// show status — the return value exists for the App Intent, which
    /// needs the outcome (specifically the transcribed text) synchronously,
    /// not via a second, racy read of published state afterward.
    @discardableResult
    func transcribeFile(at url: URL, writeSidecar: Bool = true) async -> FileTranscriptionOutcome {
        guard appState.phase == .idle else {
            let refusal: FileTranscriptionOutcome = appState.phase == .installingUpdate ? .restartingToUpdate : .busy
            setOutcome(refusal)
            return refusal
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
        let outcome = await runTranscription(at: url, engine: engine, writeSidecar: writeSidecar)
        setOutcome(outcome)
        appState.transition(to: .idle)
        return outcome
    }

    private func runTranscription(
        at url: URL, engine: TranscriptionEngineKind, writeSidecar: Bool
    ) async -> FileTranscriptionOutcome {
        let decoded: DecodedAudioFile
        do {
            decoded = try await AudioFileDecoder.decode(fileURL: url)
        } catch is CancellationError {
            return .cancelled
        } catch {
            Log.asr.error("File transcription decode failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
        if Task.isCancelled {
            return .cancelled
        }
        // Like the live-dictation path (`DictationOutcomeBuilder`), apply
        // `SpeechTrimming.minimumTranscribableSamples`: a file shorter than
        // Parakeet's ~300ms floor would reach `AsrManager.transcribe` and
        // throw a raw, untranslated `invalidAudioData` error instead of the
        // friendly "no words recognized" message used for an empty
        // transcript below.
        guard decoded.samples.count >= SpeechTrimming.minimumTranscribableSamples else {
            return .failed(String(localized: "No words were recognized in that file."))
        }
        do {
            // Vocabulary terms apply to file transcription too (boosting and
            // Apple Speech contextualStrings). Same gate as
            // `DictationOutcomeBuilder`'s own `terms` resolution.
            let terms = settings.vocabularyBoostingEnabled ? vocabulary.allTerms() : []
            var transcript = try await modelManager.transcribe(
                decoded.samples, language: settings.dictationLanguage, using: engine,
                terms: terms, includeWordConfidence: settings.uncertainWordsMode.tracksWordConfidence
            )
            try Task.checkCancellation()
            transcript = await boosted(transcript, terms: terms, audioSamples: decoded.samples)
            // Engines and rescoring may finish normally after a cancel; nothing
            // is committed (History, clipboard, sidecar) once the caller has
            // given up.
            try Task.checkCancellation()
            let text = TextNormalizer.normalize(transcript.text)
            guard !text.isEmpty else {
                return .failed(String(localized: "No words were recognized in that file."))
            }
            // The transcript is recorded before the sidecar export, so an
            // unwritable destination can't lose a result that already cost
            // a full recognition pass.
            copyToClipboard(text)
            history.record(
                text: text, rawText: transcript.text, targetAppBundleID: nil, duration: decoded.duration,
                engine: engine.rawValue, tokenTimings: transcript.tokenTimings
            )
            return .completed(
                sourceFileName: url.lastPathComponent,
                export: writeSidecar ? Self.exportSidecar(text, beside: url) : .skipped,
                text: text
            )
        } catch is CancellationError {
            return .cancelled
        } catch {
            Log.asr.error("File transcription failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// Post-hoc acoustic CTC rescoring for Parakeet/Nemotron,
    /// mirroring `DictationOutcomeBuilder.boosted(_:terms:audioSamples:)`
    /// exactly — passing `terms` into `modelManager.transcribe` alone only
    /// helps Apple Speech's contextualStrings; Parakeet/Nemotron's own
    /// vocabulary mechanism runs here, post-hoc, once the complete audio
    /// and token timings are available.
    private func boosted(_ transcript: Transcript, terms: [VocabularyBoostTerm], audioSamples: [Float]) async -> Transcript {
        guard !terms.isEmpty, !transcript.vocabularyApplied else { return transcript }
        let text = await VocabularyBooster.rescore(
            transcript: transcript.text, tokenTimings: transcript.tokenTimings,
            audioSamples: audioSamples, terms: terms, model: vocabularyBoosting
        )
        return Transcript(text: text, detectedLanguageCode: transcript.detectedLanguageCode, tokenTimings: transcript.tokenTimings)
    }

    private static func exportSidecar(_ text: String, beside sourceURL: URL) -> FileTranscriptionExport {
        let destination = destinationURL(for: sourceURL)
        do {
            try text.write(to: destination, atomically: true, encoding: .utf8)
            return .saved(destination)
        } catch {
            Log.asr.error("Could not export the transcript: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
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

#if DEBUG
    extension FileTranscriptionCoordinator {
        /// Lets the screenshot run show a status line without transcribing a file.
        func showOutcomeForScreenshot(_ outcome: FileTranscriptionOutcome) {
            setOutcome(outcome)
        }
    }
#endif
