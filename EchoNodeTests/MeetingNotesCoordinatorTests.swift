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
        if let thrown = coordinator.error {
            #expect(thrown as? StubError == failure)
        } else {
            Issue.record("Expected the thrown error to be kept")
        }
        #expect(coordinator.progress == nil)
        #expect(state.phase == .idle)
    }

    /// A dependency that throws `CancellationError` without the surrounding task
    /// being cancelled still ended the run, so it is a cancellation, never a
    /// failure.
    @Test(arguments: [MeetingNotesStage.transcribing, .releasingSpeechModel, .diarizing])
    func aDependencyCancellationIsReportedAsCancelledNotFailed(at stage: MeetingNotesStage) async {
        let state = AppState()
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in
                if stage == .transcribing {
                    throw CancellationError()
                }
                return MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1)
            },
            releaseSpeechModel: {
                if stage == .releasingSpeechModel {
                    throw CancellationError()
                }
            },
            diarize: { _, _ in
                if stage == .diarizing {
                    throw CancellationError()
                }
                return []
            },
            summarize: { _, _ in [] }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: true))
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .cancelled)
        #expect(coordinator.failedStage == nil)
        #expect(coordinator.error == nil)
        #expect(coordinator.result == nil)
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
        let gate = TestGate()
        let hold: @MainActor (MeetingNotesStage) async -> Void = { stage in
            guard stage == heldStage else { return }
            await gate.arrive()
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
        await gate.waitUntilArrived()
        coordinator.cancel()
        #expect(state.phase == .transcribingFile)
        await gate.open()
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .cancelled)
        #expect(coordinator.result == nil)
        #expect(state.phase == .idle)
    }

    @Test func cancellationDuringFinalCleanupDiscardsTheResult() async {
        let state = AppState()
        let gate = TestGate()
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [], duration: 1) },
            releaseSpeechModel: {}, diarize: { _, _ in [] }, summarize: { _, _ in [] },
            finish: { await gate.arrive() }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: false))
        await gate.waitUntilArrived()
        coordinator.cancel()
        await gate.open()
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .cancelled)
        #expect(coordinator.result == nil)
        #expect(state.phase == .idle)
    }

    /// `.completed` and the result appear only once final cleanup has resolved,
    /// so a run is never completed and then retracted.
    @Test func theCompletedStateIsNotPublishedBeforeFinalCleanup() async {
        let state = AppState()
        let gate = TestGate()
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
                await gate.arrive()
            }
        )
        coordinator = made
        #expect(made.start(fileURL: url, includeNotes: false))
        await gate.waitUntilArrived()
        #expect(stageDuringCleanup != .completed)
        #expect(resultDuringCleanup == nil)
        await gate.open()
        await made.waitUntilFinished()
        #expect(made.stage == .completed)
        #expect(made.result != nil)
    }

    /// Once cleanup starts, a callback from this very run must not repopulate
    /// `progress` while the cleanup is suspended.
    @Test func progressIsRefusedOnceFinalCleanupBegins() async throws {
        let state = AppState()
        let gate = TestGate()
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)] },
            summarize: { _, _ in [] },
            finish: { await gate.arrive() }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: false))
        let runID = try #require(coordinator.activeRunID)
        await gate.waitUntilArrived()
        #expect(!coordinator.acceptsProgress)
        #expect(coordinator.progress == nil)

        coordinator.applyProgress(completed: 1, total: 2, runID: runID, stage: .diarizing)
        #expect(coordinator.progress == nil)

        await gate.open()
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .completed)
        #expect(coordinator.progress == nil)
    }

    /// A late progress callback from a finished run must not publish into the
    /// next run just because that run happens to sit in the same stage. Both
    /// gates go through `applyProgress`, which is what the real callbacks use.
    @Test func aLateCallbackFromAnEarlierRunIsIgnored() async throws {
        let state = AppState()
        let gate = TestGate()
        var runs = 0
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in MeetingTranscriptionResult(words: [MeetingWord(text: "hello", start: 0, end: 1)], duration: 1) },
            releaseSpeechModel: {},
            diarize: { _, _ in
                runs += 1
                if runs > 1 {
                    await gate.arrive()
                }
                return runs == 1 ? [MeetingSpeakerTurn(speaker: "S1", start: 0, end: 1)] : []
            },
            summarize: { _, _ in [] }
        )
        #expect(coordinator.start(fileURL: url, includeNotes: false))
        let firstRunID = try #require(coordinator.activeRunID)
        await coordinator.waitUntilFinished()
        #expect(coordinator.stage == .completed)

        #expect(coordinator.start(fileURL: url, includeNotes: false))
        let secondRunID = try #require(coordinator.activeRunID)
        await gate.waitUntilArrived()
        #expect(coordinator.stage == .diarizing)

        // The previous run's callback, arriving while this run holds the same
        // stage, is rejected by run identity alone.
        coordinator.applyProgress(completed: 3, total: 4, runID: firstRunID, stage: .diarizing)
        #expect(coordinator.progress == nil)
        // The current run's own callback still publishes.
        coordinator.applyProgress(completed: 1, total: 4, runID: secondRunID, stage: .diarizing)
        #expect(coordinator.progress == 0.25)
        // And the previous run still cannot overwrite it afterwards.
        coordinator.applyProgress(completed: 3, total: 4, runID: firstRunID, stage: .diarizing)
        #expect(coordinator.progress == 0.25)
        // A wrong stage is rejected too, even for the current run.
        coordinator.applyProgress(completed: 3, total: 4, runID: secondRunID, stage: .summarizing)
        #expect(coordinator.progress == 0.25)

        await gate.open()
        await coordinator.waitUntilFinished()
        #expect(coordinator.progress == nil)
    }
}
