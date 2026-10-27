@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HUDAnnouncerTests {
    private final class Spoken {
        var lines: [String] = []
    }

    private final class Rig {
        let appState = AppState()
        let spoken = Spoken()
        let announcer: HUDAnnouncer

        init() {
            let appState = appState
            let spoken = spoken
            announcer = HUDAnnouncer(
                content: {
                    HUDPillContent.resolve(HUDPillContent.Inputs(
                        phase: appState.phase, mode: appState.hudMode, cancelConfirmationPending: appState.cancelConfirmationPending,
                        flash: appState.hudFlash, undoOffered: appState.requestCleanupUndo != nil
                    ))
                },
                post: { spoken.lines.append($0) }
            )
        }

        /// Lets the observation callbacks (they hop through a `Task`) run.
        func settle() async {
            for _ in 0 ..< 5 {
                await Task.yield()
            }
        }
    }

    @Test func aFlashIsSpokenOnceWithItsVisibleText() async {
        let rig = Rig()
        rig.appState.hudFlash = .noSpeech
        await rig.settle()
        #expect(rig.spoken.lines == [HUDFlash.noSpeech.message])
    }

    @Test func startingARecordingAnnouncesItAndTheProgressPhasesThatFollowStaySilent() async {
        let rig = Rig()
        rig.appState.transition(to: .recording)
        await rig.settle()
        rig.appState.transition(to: .transcribing)
        await rig.settle()
        rig.appState.transition(to: .inserting)
        await rig.settle()
        #expect(rig.spoken.lines == [HUDPillContent.recording(.dictation).announcement])
    }

    @Test func theCancelPromptIsAnnouncedWhenItAppears() async {
        let rig = Rig()
        rig.appState.transition(to: .recording)
        await rig.settle()
        rig.appState.cancelConfirmationPending = true
        await rig.settle()
        #expect(rig.spoken.lines.last == HUDPillContent.cancelConfirmation.announcement)
        #expect(rig.spoken.lines.count == 2)
    }

    @Test func theUndoOfferIsAnnouncedAndTheEmptyPillAfterItIsNot() async {
        let rig = Rig()
        rig.appState.requestCleanupUndo = {}
        await rig.settle()
        rig.appState.requestCleanupUndo = nil
        await rig.settle()
        #expect(rig.spoken.lines == [HUDPillContent.undoOffer.announcement])
    }

    @Test func theSameFlashTwiceInARowIsAnnouncedAgainOnlyAfterTheGap() async {
        let rig = Rig()
        rig.appState.hudFlash = .insertionFailed
        await rig.settle()
        rig.appState.hudFlash = .insertionFailed
        await rig.settle()
        #expect(rig.spoken.lines.count == 1)
        rig.appState.hudFlash = nil
        await rig.settle()
        rig.appState.hudFlash = .insertionFailed
        await rig.settle()
        #expect(rig.spoken.lines.count == 2)
    }
}
