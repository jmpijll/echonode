@testable import EchoNode
import Foundation
import Testing

@MainActor
struct HUDFlashTests {
    private func capture(_ transcript: String, shouldPressEnter: Bool = false) -> CapturedDictation {
        CapturedDictation(
            transcript: transcript, rawTranscript: transcript, duration: 1, shouldPressEnter: shouldPressEnter,
            engine: .parakeet, tokenTimings: nil
        )
    }

    // MARK: - Outcome mapping

    @Test func silenceFlashesNoSpeech() {
        #expect(CaptureOutcome.silence.hudFlash == .noSpeech)
        #expect(CommandOutcome.silence.hudFlash == .noSpeech)
    }

    @Test func aTranscriptWithNoWordsFlashesNoSpeech() {
        #expect(CaptureOutcome.transcribed(capture("")).hudFlash == .noSpeech)
    }

    @Test func anEnterOnlyDictationIsNotNoSpeech() {
        #expect(CaptureOutcome.transcribed(capture("", shouldPressEnter: true)).hudFlash == nil)
    }

    @Test func aNormalDictationFlashesNothingOnItsOwn() {
        #expect(CaptureOutcome.transcribed(capture("hello")).hudFlash == nil)
        #expect(CommandOutcome.completed(CommandResult(instruction: "x", text: "y", engine: .parakeet)).hudFlash == nil)
    }

    @Test func outcomesWithTheirOwnStatusLineStayOutOfTheHUD() {
        #expect(CaptureOutcome.disabled.hudFlash == nil)
        #expect(CaptureOutcome.modelPreparing(progress: 0.5).hudFlash == nil)
        #expect(CaptureOutcome.failed("boom").hudFlash == nil)
        #expect(CommandOutcome.unavailable.hudFlash == nil)
    }

    @Test func insertionDeliveriesMapToTheirFlash() {
        #expect(InsertionDelivery.failed.hudFlash == .insertionFailed)
        #expect(InsertionDelivery.delivered(via: .clipboardPaste).hudFlash == .pastedViaClipboard)
        #expect(InsertionDelivery.delivered(via: .accessibility).hudFlash == nil)
        #expect(InsertionDelivery.delivered(via: nil).hudFlash == nil, "an enter-only dictation inserted nothing to report")
        #expect(!InsertionDelivery.copiedToClipboard.succeeded)
        #expect(InsertionDelivery.copiedToClipboard.hudFlash == .copiedToClipboard)
    }

    @Test func problemsStayUpLongerThanNotices() {
        #expect(HUDFlash.insertionFailed.duration > HUDFlash.noSpeech.duration)
        #expect(HUDFlash.microphoneAccessNeeded.duration > HUDFlash.cleanupUndone.duration)
        #expect(HUDFlash.undoCopiedToClipboard.duration > HUDFlash.cleanupUndone.duration)
    }

    @Test(arguments: [
        HUDFlash.noSpeech, .pastedViaClipboard, .microphoneAccessNeeded, .insertionFailed, .historySaveFailed,
        .insertionAndHistorySaveFailed, .cleanupUndone, .undoCopiedToClipboard, .languageSwitched("German"),
        .languageSuggestionsOff, .protectedFieldNotRead
    ])
    func everyFlashHasATextAndAGlyph(flash: HUDFlash) {
        #expect(!flash.message.isEmpty)
        #expect(!flash.symbol.isEmpty)
    }

    @Test func historySaveFailuresAreProblemsWithoutActionButtons() {
        #expect(HUDFlash.historySaveFailed.isProblem)
        #expect(HUDFlash.historySaveFailed.action == nil)
        #expect(HUDFlash.insertionAndHistorySaveFailed.isProblem)
        #expect(HUDFlash.insertionAndHistorySaveFailed.action == nil)
    }

    @Test func switchingAndOptingOutAreNotProblems() {
        #expect(!HUDFlash.languageSwitched("German").isProblem)
        #expect(!HUDFlash.languageSuggestionsOff.isProblem)
    }

    // MARK: - Presenter

    private final class Visibility {
        var presented = 0
        var dismissed = 0
    }

    private func presenter(_ appState: AppState, _ clock: ManualClock, _ visibility: Visibility) -> HUDFlashPresenter {
        HUDFlashPresenter(
            appState: appState, clock: clock,
            present: { visibility.presented += 1 },
            dismiss: { visibility.dismissed += 1 }
        )
    }

    private func waitForSleeper(_ clock: ManualClock) async {
        while !clock.hasSleepers {
            await Task.yield()
        }
    }

    @Test func aFlashShowsThenDismissesAfterItsDuration() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)

        presenter.flash(.noSpeech)
        #expect(appState.hudFlash == .noSpeech)
        #expect(visibility.presented == 1)

        await waitForSleeper(clock)
        clock.advance(by: HUDFlash.noSpeech.duration)
        while visibility.dismissed == 0 {
            await Task.yield()
        }

        #expect(appState.hudFlash == nil)
        #expect(visibility.dismissed == 1)
    }

    @Test func cancellingDropsTheFlashWithoutHidingThePanel() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)

        presenter.flash(.insertionFailed)
        await waitForSleeper(clock)
        presenter.cancel()
        clock.advance(by: .seconds(60))
        await Task.yield()

        #expect(appState.hudFlash == nil)
        #expect(visibility.dismissed == 0, "a recording took the panel over; it must stay up")
    }

    @Test func aNewFlashReplacesTheOneStillShowing() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)

        presenter.flash(.noSpeech)
        presenter.flash(.pastedViaClipboard)
        await waitForSleeper(clock)

        #expect(appState.hudFlash == .pastedViaClipboard)
        clock.advance(by: HUDFlash.pastedViaClipboard.duration)
        while visibility.dismissed == 0 {
            await Task.yield()
        }
        #expect(visibility.dismissed == 1)
    }

    // MARK: - Handing the pill on

    @Test func aFlashHandsOverOnlyOnceItsMessageHasGone() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)
        var dismissedWhenHandedOver = -1
        var handedOver = 0

        presenter.flash(.cleanupUndone) {
            dismissedWhenHandedOver = visibility.dismissed
            handedOver += 1
        }
        await waitForSleeper(clock)
        #expect(handedOver == 0, "nothing takes the pill over while the message is still up")

        clock.advance(by: HUDFlash.cleanupUndone.duration)
        while handedOver == 0 {
            await Task.yield()
        }

        #expect(handedOver == 1)
        #expect(dismissedWhenHandedOver == 1, "the message is hidden before the next content appears")
    }

    @Test func aReplacedFlashNeverHandsOver() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)
        var handedOver = 0

        presenter.flash(.noSpeech) { handedOver += 1 }
        presenter.flash(.pastedViaClipboard)
        await waitForSleeper(clock)
        clock.advance(by: .seconds(60))
        await Task.yield()

        #expect(handedOver == 0, "the replaced flash's follow-up content is dropped with it")
    }

    @Test func aCancelledFlashNeverHandsOver() async {
        let appState = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(appState, clock, visibility)
        var handedOver = 0

        presenter.flash(.insertionFailed) { handedOver += 1 }
        await waitForSleeper(clock)
        presenter.cancel()
        clock.advance(by: .seconds(60))
        await Task.yield()

        #expect(handedOver == 0, "a recording taking the panel over must not get a stale suggestion behind it")
    }

    @Test func failedRecordingCancelsQueuedFollowUpBeforeHUDShows() async {
        let state = AppState()
        let clock = ManualClock()
        let visibility = Visibility()
        let presenter = presenter(state, clock, visibility)
        var handedOver = false
        presenter.flash(.noSpeech) { handedOver = true }
        await waitForSleeper(clock)
        state.transition(to: .recording)
        state.transition(to: .idle)
        clock.advance(by: .seconds(60))
        await Task.yield()
        #expect(!handedOver)
        #expect(state.hudFlash == nil)
    }
}
