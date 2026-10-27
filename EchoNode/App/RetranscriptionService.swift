import Foundation
import Observation

/// Library → "Transcribe Again With ▸": runs a dictation's kept recording
/// through another Speech Engine and hands the result back to the user to
/// copy or use to replace the entry's text. Nothing is ever replaced here
/// without that explicit choice.
///
/// It takes the same shared phase machine every other engine user does
/// (`.transcribingFile`: audio that already exists, nothing inserted), and
/// refuses to start while the app is busy or the engine is in use — the gate
/// "Remove Download" uses (`ModelManager.isInUse`) — so it can never overlap
/// a dictation, a Command, a file transcription or a recovery on the same
/// engine. Decoding runs on the concurrent pool and recognition inside the
/// engine's own actor, so the main thread only awaits.
@MainActor @Observable final class RetranscriptionService {
    /// Another transcription of an entry's audio, waiting for the user to
    /// decide what to do with it.
    struct Candidate: Identifiable {
        let id = UUID()
        let entry: DictationHistoryEntry
        let engine: TranscriptionEngineKind
        let text: String
        let rawText: String
    }

    private let appState: AppState
    private let modelManager: ModelManager
    private let transcriber: DictationOutcomeBuilder
    private let history: HistoryStore

    /// Name of the recording being transcribed, for the row's spinner.
    private(set) var runningRecording: String?
    var candidate: Candidate?
    /// Set when an attempt produced nothing; the Library shows it once.
    var failureMessage: String?

    init(appState: AppState, modelManager: ModelManager, transcriber: DictationOutcomeBuilder, history: HistoryStore) {
        self.appState = appState
        self.modelManager = modelManager
        self.transcriber = transcriber
        self.history = history
    }

    /// Whether "Transcribe Again With" may offer `engine` right now: it must be
    /// downloaded, and neither it nor the app may be busy.
    func canStart(using engine: TranscriptionEngineKind) -> Bool {
        guard runningRecording == nil, appState.phase == .idle, !modelManager.isInUse(engine) else { return false }
        return modelManager.status[engine] == .ready
    }

    func retranscribe(_ entry: DictationHistoryEntry, using engine: TranscriptionEngineKind) async {
        guard canStart(using: engine) else { return }
        guard let name = entry.audioFileName, let recordings = history.recordings, let url = recordings.url(for: name),
              recordings.contains(name)
        else {
            failureMessage = String(localized: "This recording is no longer available.")
            return
        }
        guard appState.transition(to: .transcribingFile) else { return }
        runningRecording = name
        await run(entry, url: url, engine: engine)
        runningRecording = nil
        appState.transition(to: .idle)
        // Using a non-selected engine loaded it; release it again now that
        // the app is idle, as after any other engine switch.
        await modelManager.requestInactiveEngineUnload()
    }

    /// Cancellation is checked after every awaited stage and is not a failure:
    /// a cancelled run publishes nothing and says nothing.
    private func run(_ entry: DictationHistoryEntry, url: URL, engine: TranscriptionEngineKind) async {
        do {
            let decoded = try await AudioFileDecoder.decode(fileURL: url)
            try Task.checkCancellation()
            let outcome = await transcriber.retranscribedOutcome(
                from: decoded.samples, engine: engine, bundleID: entry.targetAppBundleID
            )
            try Task.checkCancellation()
            switch outcome {
            case let .transcribed(capture) where !capture.transcript.isEmpty:
                candidate = Candidate(entry: entry, engine: engine, text: capture.transcript, rawText: capture.rawTranscript)
            case let .failed(message):
                failureMessage = message
            default:
                failureMessage = String(localized: "No words were recognized in this recording.")
            }
        } catch is CancellationError {
            Log.asr.info("Transcribing a kept recording again was cancelled")
        } catch {
            Log.asr.error("Could not read a kept recording: \(error.localizedDescription, privacy: .public)")
            failureMessage = error.localizedDescription
        }
    }

    /// Writes the result over the entry's text. A no-op if the entry was
    /// deleted while the result was on screen.
    func replaceText(with candidate: Candidate) {
        defer { self.candidate = nil }
        guard candidate.entry.modelContext != nil, !candidate.entry.isDeleted else { return }
        history.replaceText(
            of: candidate.entry, text: candidate.text, rawText: candidate.rawText, engine: candidate.engine.rawValue
        )
    }
}
