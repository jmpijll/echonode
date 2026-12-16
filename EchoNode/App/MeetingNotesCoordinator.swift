import Foundation
import Observation

nonisolated struct MeetingNotesResult: Sendable {
    let lines: [MeetingTranscriptLine]
    let notes: [String]
    let duration: TimeInterval
    let notesFailed: Bool
}

nonisolated enum MeetingNotesStage: Equatable {
    case idle
    case transcribing
    case releasingSpeechModel
    case diarizing
    case summarizing
    case completed
    case cancelled
    case failed
}

/// Owns the app phase from the first stage until every stage has stopped.
///
/// Every run is tagged with its own `runID`. Progress callbacks and the
/// terminal state are only published while that run is still the active one, so
/// a callback arriving after a run was cancelled or replaced can never land in a
/// newer run's UI.
@MainActor @Observable final class MeetingNotesCoordinator {
    typealias Transcribe = @MainActor (URL) async throws -> MeetingTranscriptionResult
    typealias Release = @MainActor () async throws -> Void
    typealias Diarize = @MainActor (URL, @escaping @Sendable (Int, Int) -> Void) async throws -> [MeetingSpeakerTurn]
    typealias Summarize = @MainActor (String, @escaping @Sendable (Int, Int) -> Void) async throws -> [String]

    private let appState: AppState
    private let canStart: @MainActor () -> Bool
    private let transcribe: Transcribe
    private let releaseSpeechModel: Release
    private let diarize: Diarize
    private let summarize: Summarize
    private let finish: @MainActor () async -> Void
    private let cancelPreparation: @MainActor () -> Void
    private var task: Task<Void, Never>?
    /// The run currently allowed to publish; `nil` between runs.
    private(set) var activeRunID: UUID?
    /// Progress is accepted until terminal cleanup begins, so a callback landing
    /// while `finish()` is suspended cannot repopulate `progress`.
    private(set) var acceptsProgress = false
    private(set) var stage: MeetingNotesStage = .idle
    private(set) var result: MeetingNotesResult?
    /// The stage that threw, kept after `stage` becomes `.failed` so a
    /// diagnostic can name it instead of only "failed".
    private(set) var failedStage: MeetingNotesStage?
    private(set) var progress: Double?
    private(set) var error: (any Error)?

    init(
        appState: AppState, canStart: @escaping @MainActor () -> Bool,
        transcribe: @escaping Transcribe, releaseSpeechModel: @escaping Release,
        diarize: @escaping Diarize, summarize: @escaping Summarize,
        finish: @escaping @MainActor () async -> Void = {},
        cancelPreparation: @escaping @MainActor () -> Void = {}
    ) {
        self.appState = appState
        self.canStart = canStart
        self.transcribe = transcribe
        self.releaseSpeechModel = releaseSpeechModel
        self.diarize = diarize
        self.summarize = summarize
        self.finish = finish
        self.cancelPreparation = cancelPreparation
    }

    @discardableResult
    func start(fileURL: URL, includeNotes: Bool) -> Bool {
        guard task == nil, appState.phase == .idle, canStart(), appState.transition(to: .transcribingFile) else { return false }
        let runID = UUID()
        activeRunID = runID
        acceptsProgress = true
        result = nil
        error = nil
        failedStage = nil
        progress = nil
        stage = .transcribing
        task = Task { await run(fileURL: fileURL, includeNotes: includeNotes, runID: runID) }
        return true
    }

    var isRunning: Bool {
        task != nil
    }

    /// The window publishes a run's History entry and Markdown file after the
    /// run ends; these keep the app from restarting for an update until it is done.
    func beginPublication() {
        appState.beginPublication()
    }

    func endPublication() {
        appState.endPublication()
    }

    /// Whether a refused `start` was because the app is restarting to install
    /// an update, so the window can say so instead of calling it busy.
    var isRestartingToUpdate: Bool {
        appState.phase == .installingUpdate
    }

    func reset() {
        guard task == nil else { return }
        activeRunID = nil
        acceptsProgress = false
        result = nil
        error = nil
        failedStage = nil
        progress = nil
        stage = .idle
    }

    func waitUntilFinished() async {
        await task?.value
    }

    func cancel() {
        task?.cancel()
        cancelPreparation()
    }

    /// A progress callback that only publishes for `runID` while it is still
    /// `stage`. The stage check alone would let a late callback from a previous
    /// run write into a newer run that happens to hold the same stage, so the run
    /// identity and the live-progress flag are both required.
    private func progressCallback(runID: UUID, stage expected: MeetingNotesStage) -> @Sendable (Int, Int) -> Void {
        { [weak self] completed, total in
            Task { @MainActor [weak self] in
                self?.applyProgress(completed: completed, total: total, runID: runID, stage: expected)
            }
        }
    }

    /// The single gate every progress callback goes through: only the run that is
    /// still active, in the stage the progress belongs to, and only until terminal
    /// cleanup starts, may publish.
    func applyProgress(completed: Int, total: Int, runID: UUID, stage expected: MeetingNotesStage) {
        guard acceptsProgress, activeRunID == runID, stage == expected, total > 0 else { return }
        progress = Double(completed) / Double(total)
    }

    private func transcriptLines(fileURL: URL, runID: UUID) async throws -> ([MeetingTranscriptLine], TimeInterval) {
        let transcript = try await transcribe(fileURL)
        try Task.checkCancellation()
        stage = .releasingSpeechModel
        try await releaseSpeechModel()
        try Task.checkCancellation()
        stage = .diarizing
        let turns = try await diarize(fileURL, progressCallback(runID: runID, stage: .diarizing))
        try Task.checkCancellation()
        let lines = SpeakerTranscript.merge(words: transcript.words, turns: SpeakerTranscript.anonymousLabels(turns))
        return (lines, transcript.duration)
    }

    private func run(fileURL: URL, includeNotes: Bool, runID: UUID) async {
        var completed: MeetingNotesResult?
        var thrown: (any Error)?
        var thrownDuring: MeetingNotesStage?
        var wasCancelled = false
        do {
            let (lines, duration) = try await transcriptLines(fileURL: fileURL, runID: runID)
            var notes: [String] = []
            var notesFailed = false
            if includeNotes {
                progress = nil
                stage = .summarizing
                let text = lines.map { "\($0.speaker ?? String(localized: "Unknown speaker")): \($0.words.joined(separator: " "))" }
                    .joined(separator: "\n")
                do {
                    notes = try await summarize(text, progressCallback(runID: runID, stage: .summarizing))
                    try Task.checkCancellation()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    notesFailed = true
                }
            }
            completed = MeetingNotesResult(lines: lines, notes: notes, duration: duration, notesFailed: notesFailed)
        } catch {
            // A stage that threw `CancellationError` is a cancellation even if it
            // did not cancel the surrounding task (a dependency closing early),
            // never a plain failure.
            wasCancelled = error is CancellationError
            thrown = error
            thrownDuring = stage
        }
        // Stop accepting progress before cleanup: a late callback from this run
        // must not repopulate `progress` while `finish()` is suspended.
        acceptsProgress = false
        progress = nil
        // Final cleanup runs before any terminal state is published: the run can
        // still be cancelled while it finishes, so a `.completed` published
        // first would have to be retracted right after.
        await finish()
        progress = nil
        if Task.isCancelled || wasCancelled || activeRunID != runID {
            stage = .cancelled
        } else if let completed {
            result = completed
            stage = .completed
        } else {
            error = thrown
            failedStage = thrownDuring
            stage = .failed
            if let thrown, let thrownDuring {
                let stageName = String(describing: thrownDuring)
                Log.app.error(
                    "Meeting notes failed during \(stageName, privacy: .public): \(thrown.localizedDescription, privacy: .public)"
                )
            }
        }
        activeRunID = nil
        appState.transition(to: .idle)
        task = nil
    }
}
