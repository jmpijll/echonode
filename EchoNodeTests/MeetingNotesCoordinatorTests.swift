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

    @Test func cancellationNeverPublishesAResult() async {
        let state = AppState()
        var continuation: CheckedContinuation<Void, Never>?
        let coordinator = MeetingNotesCoordinator(
            appState: state, canStart: { true },
            transcribe: { _ in
                await withCheckedContinuation { continuation = $0 }
                return MeetingTranscriptionResult(words: [], duration: 1)
            },
            releaseSpeechModel: {}, diarize: { _, _ in [] }, summarize: { _, _ in [] }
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
}
