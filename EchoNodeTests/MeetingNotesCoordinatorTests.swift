@testable import EchoNode
import Foundation
import Testing

@MainActor struct MeetingNotesCoordinatorTests {
    private let url = URL(fileURLWithPath: "/test.wav")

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
}
