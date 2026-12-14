@testable import EchoNode
import Foundation
import Testing

@MainActor struct MeetingNotesCoordinatorTests {
    private let url = URL(fileURLWithPath: "/test.wav")

    enum StubError: Error, Equatable { case transcribe, release, diarize }

    @Test func runsStagesInOrderAndReleasesThePhase() async {
        let state = AppState()
        var stages: [String] = []
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in
                stages.append("transcribe")
                return MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1)
            },
            releaseSpeechModel: { stages.append("release") },
            diarize: { _, _ in
                stages.append("diarize")
                return [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)]
            },
            summarize: { _, _ in stages.append("notes")
                return ["draft"]
            }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: true))
        #expect(state.phase == .transcribingFile)
        await coordinator.waitUntilFinished()
        #expect(stages == ["transcribe", "release", "diarize", "notes"])
        #expect(coordinator.result?.notes == ["draft"])
        #expect(coordinator.stage == .completed)
        #expect(coordinator.failedStage == nil)
        #expect(state.phase == .idle)
    }

    @Test func notesFailureKeepsTheSpeakerTranscript() async {
        let state = AppState()
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in [MeetingSpeakerTurn(speaker: "speaker", start: 0, end: 1)] },
            summarize: { _, _ in throw MeetingNotesError.unavailable }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: true))
        await coordinator.waitUntilFinished()
        #expect(coordinator.result?.notesFailed == true)
        #expect(coordinator.result?.lines.first?.words == ["hello"])
        #expect(coordinator.stage == .completed)
    }

    @Test(arguments: [
        (StubError.transcribe, MeetingNotesStage.transcribing),
        (.release, .releasingSpeechModel),
        (.diarize, .diarizing)
    ])
    func aThrownErrorFailsTheRunAtItsStage(failure: StubError, failingStage: MeetingNotesStage) async {
        let state = AppState()
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in
                if failure == .transcribe {
                    throw failure
                }
                return MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1)
            },
            releaseSpeechModel: {
                if failure == .release {
                    throw failure
                }
            },
            diarize: { _, _ in
                if failure == .diarize {
                    throw failure
                }
                return [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)]
            },
            summarize: { _, _ in [] }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: true))
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .failed)
        #expect(coordinator.failedStage == failingStage)
        #expect(coordinator.result == nil)
        #expect(coordinator.error as? StubError == failure)
        #expect(coordinator.progress == nil)
        #expect(state.phase == .idle)
    }

    @Test func refusesToStartWhenAppIsBusy() {
        let state = AppState()
        #expect(state.transition(to: .recording))
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true }, transcribe: { _ in throw CancellationError() },
            releaseSpeechModel: {}, diarize: { _, _ in [] }, summarize: { _, _ in [] }
        )
        #expect(!coordinator.start(fileURL: url, includeNotes: false))
        #expect(state.phase == .recording)
    }

    @Test(arguments: [MeetingNotesStage.transcribing, .releasingSpeechModel, .diarizing, .summarizing])
    func cancellationNeverPublishesAResult(at heldStage: MeetingNotesStage) async {
        let state = AppState()
        var continuation: CheckedContinuation<Void, Never>?
        let hold: @MainActor (MeetingNotesStage) async -> Void = { stage in
            guard stage == heldStage else { return }
            await withCheckedContinuation { continuation = $0 }
        }
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in
                await hold(.transcribing)
                return MeetingTranscriptionResult(words: [], duration: 1)
            },
            releaseSpeechModel: { await hold(.releasingSpeechModel) },
            diarize: { _, _ in await hold(.diarizing)
                return []
            },
            summarize: { _, _ in await hold(.summarizing)
                return []
            }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: true))
        while continuation == nil {
            await Task.yield()
        }
        coordinator.cancel()
        #expect(state.phase == .transcribingFile)
        continuation?.resume()
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .cancelled)
        #expect(coordinator.result == nil)
        #expect(state.phase == .idle)
    }

    @Test func cancellationDuringFinalCleanupDiscardsTheResult() async {
        let state = AppState()
        var continuation: CheckedContinuation<Void, Never>?
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [], duration: 1) },
            releaseSpeechModel: {}, diarize: { _, _ in [] }, summarize: { _, _ in [] },
            finish: { await withCheckedContinuation { continuation = $0 } }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: false))
        while continuation == nil {
            await Task.yield()
        }
        coordinator.cancel()
        continuation?.resume()
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .cancelled)
        #expect(coordinator.result == nil)
        #expect(state.phase == .idle)
    }

    /// `.completed` and the result appear only once final cleanup has resolved,
    /// so a run is never completed and then retracted.
    @Test func theCompletedStateIsNotPublishedBeforeFinalCleanup() async {
        let state = AppState()
        var stageDuringCleanup: MeetingNotesStage?
        var resultDuringCleanup: MeetingNotesResult?
        var coordinator: MeetingNotesCoordinator?
        let made = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {}, diarize: { _, _ in [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)] },
            summarize: { _, _ in [] },
            finish: {
                stageDuringCleanup = coordinator?.stage
                resultDuringCleanup = coordinator?.result
            }
        )
        coordinator = made
        #expect(made.start(fileURL: url, includeNotes: false))
        await made.waitUntilFinished()
        #expect(stageDuringCleanup != .completed)
        #expect(resultDuringCleanup == nil)
        #expect(made.stage == .completed)
        #expect(made.result != nil)
    }

    /// A late progress callback from a finished run must not publish into the
    /// next run just because that run happens to sit in the same stage.
    @Test func aDelayedProgressCallbackFromAnEarlierRunIsIgnored() async {
        let state = AppState()
        var firstRunProgress: (@Sendable (Int, Int) -> Void)?
        var secondRunProgress: (@Sendable (Int, Int) -> Void)?
        var holdSecondRun: CheckedContinuation<Void, Never>?
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, progress in
                guard firstRunProgress != nil else {
                    firstRunProgress = progress
                    return [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)]
                }
                secondRunProgress = progress
                await withCheckedContinuation { holdSecondRun = $0 }
                return []
            },
            summarize: { _, _ in [] }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: false))
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .completed)

        #expect(coordinator.start(fileURL: url, includeNotes: false))
        while holdSecondRun == nil {
            await Task.yield()
        }
        #expect(coordinator.stage == .diarizing)
        // The current run's own callback still publishes...
        secondRunProgress?(1, 4)
        await publishProgress(in: coordinator, until: 0.25)
        #expect(coordinator.progress == 0.25)
        // ...while the previous run's late callback is rejected.
        firstRunProgress?(3, 4)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(coordinator.progress == 0.25)

        holdSecondRun?.resume()
        await coordinator.waitUntilFinished()
        #expect(coordinator.progress == nil)
    }

    /// Progress is published from a detached main-actor task, so wait for it
    /// deterministically instead of assuming one `Task.yield()` is enough.
    private func publishProgress(in coordinator: MeetingNotesCoordinator, until expected: Double) async {
        for _ in 0 ..< 100 where coordinator.progress != expected {
            await Task.yield()
        }
    }
}
