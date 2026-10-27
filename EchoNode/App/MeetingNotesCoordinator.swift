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
    private(set) var stage: MeetingNotesStage = .idle
    private(set) var result: MeetingNotesResult?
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
        result = nil
        error = nil
        progress = nil
        stage = .transcribing
        task = Task { await run(fileURL: fileURL, includeNotes: includeNotes) }
        return true
    }

    var isRunning: Bool {
        task != nil
    }

    func reset() {
        guard task == nil else { return }
        result = nil
        error = nil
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

    private func transcriptLines(fileURL: URL) async throws -> ([MeetingTranscriptLine], TimeInterval) {
        let transcript = try await transcribe(fileURL)
        try Task.checkCancellation()
        stage = .releasingSpeechModel
        try await releaseSpeechModel()
        try Task.checkCancellation()
        stage = .diarizing
        let turns = try await diarize(fileURL) { [weak self] completed, total in
            Task { @MainActor [weak self] in
                guard self?.stage == .diarizing, total > 0 else { return }
                self?.progress = Double(completed) / Double(total)
            }
        }
        try Task.checkCancellation()
        let lines = SpeakerTranscript.merge(words: transcript.words, turns: SpeakerTranscript.anonymousLabels(turns))
        return (lines, transcript.duration)
    }

    private func run(fileURL: URL, includeNotes: Bool) async {
        do {
            let (lines, duration) = try await transcriptLines(fileURL: fileURL)
            var notes: [String] = []
            var notesFailed = false
            if includeNotes {
                progress = nil
                stage = .summarizing
                let text = lines.map { "\($0.speaker ?? String(localized: "Unknown speaker")): \($0.words.joined(separator: " "))" }
                    .joined(separator: "\n")
                do {
                    notes = try await summarize(text) { [weak self] completed, total in
                        Task { @MainActor [weak self] in
                            guard self?.stage == .summarizing, total > 0 else { return }
                            self?.progress = Double(completed) / Double(total)
                        }
                    }
                    try Task.checkCancellation()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    notesFailed = true
                }
            }
            result = MeetingNotesResult(lines: lines, notes: notes, duration: duration, notesFailed: notesFailed)
            stage = .completed
        } catch is CancellationError {
            stage = .cancelled
        } catch {
            if Task.isCancelled {
                stage = .cancelled
            } else {
                self.error = error
                stage = .failed
            }
        }
        progress = nil
        await finish()
        if Task.isCancelled {
            result = nil
            stage = .cancelled
        }
        appState.transition(to: .idle)
        task = nil
    }
}
