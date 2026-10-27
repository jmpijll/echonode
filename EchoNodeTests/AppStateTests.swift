@testable import EchoNode
import Testing

@MainActor
struct AppStateTests {
    @Test func startsIdle() {
        #expect(AppState().phase == .idle)
    }

    @Test func theRecordingStartIsKnownOnlyWhileRecording() {
        let state = AppState()
        #expect(state.recordingStartedAt == nil)
        state.transition(to: .recording)
        #expect(state.recordingStartedAt != nil)
        state.transition(to: .transcribing)
        #expect(state.recordingStartedAt == nil)
    }

    @Test func validTransitionUpdatesPhaseAndReturnsTrue() {
        let state = AppState()
        #expect(state.transition(to: .recording))
        #expect(state.phase == .recording)
    }

    @Test func invalidTransitionKeepsPhaseAndReturnsFalse() {
        let state = AppState()
        #expect(!state.transition(to: .inserting))
        #expect(state.phase == .idle)
    }

    @Test func fullDictationCycleReturnsToIdle() {
        let state = AppState()
        for phase in [AppPhase.recording, .transcribing, .inserting, .idle] {
            #expect(state.transition(to: phase))
        }
        #expect(state.phase == .idle)
    }

    @Test func abortedRecordingReturnsToIdle() {
        let state = AppState()
        state.transition(to: .recording)
        #expect(state.transition(to: .idle))
        #expect(state.phase == .idle)
    }
}

@MainActor
struct AppStateCaptureReservationTests {
    @Test func enrollmentAndRecoveryAreOnlyReachableFromIdle() {
        for phase in [AppPhase.enrollingVoice, .recoveringRecording] {
            #expect(AppPhase.idle.canTransition(to: phase))
            #expect(phase.canTransition(to: .idle))
            for other in AppPhase.allCases where other != .idle {
                #expect(!other.canTransition(to: phase), "\(other) must not be able to enter \(phase)")
                #expect(!phase.canTransition(to: other), "\(phase) must only exit to idle")
            }
        }
    }

    @Test func onlyTheReservingPhasesCarryAReservation() {
        #expect(AppPhase.enrollingVoice.captureReservation == .voiceEnrollment)
        #expect(AppPhase.recoveringRecording.captureReservation == .recordingRecovery)
        for phase in AppPhase.allCases where phase != .enrollingVoice && phase != .recoveringRecording {
            #expect(phase.captureReservation == nil)
        }
    }

    @Test func recoveryWaitsForIdleInsteadOfOverlappingLiveWork() async {
        let state = AppState()
        state.transition(to: .recording)

        let entered = Task { await state.enterWhenIdle(.recoveringRecording, pollInterval: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(state.phase == .recording, "live dictation is never displaced")

        state.transition(to: .idle)
        #expect(await entered.value)
        #expect(state.phase == .recoveringRecording)
        #expect(!state.transition(to: .recording), "a hotkey during recovery is refused")
    }

    @Test func aCancelledWaiterReturnsFalseAndLeavesTheOtherPhaseAlone() async {
        let state = AppState()
        state.transition(to: .recording)

        let waiter = Task { await state.enterWhenIdle(.recoveringRecording, pollInterval: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(20))
        waiter.cancel()

        #expect(await waiter.value == false)
        #expect(state.phase == .recording, "a cancelled waiter must not transition, or its caller would release someone else's phase")
    }

    @Test func aWaiterCancelledBeforeStartingNeverEntersTheIdlePhase() async {
        let state = AppState()
        let waiter = Task { await state.enterWhenIdle(.recoveringRecording) }
        waiter.cancel()

        #expect(await waiter.value == false)
        #expect(state.phase == .idle)
    }

    @Test func refusedStartsSurfaceTheReservationForDictationAndCommandMode() throws {
        for phase in AppPhase.allCases {
            let dictation = CaptureOutcome.refusedStart(during: phase)
            let command = CommandOutcome.refusedStart(during: phase)
            if phase.captureReservation == nil {
                #expect(dictation == nil && command == nil, "\(phase) is not a reservation")
                continue
            }
            let dictationText = try #require(dictation).statusDescription
            let commandText = try #require(command).statusDescription
            #expect(dictationText.isEmpty == false)
            #expect(commandText.isEmpty == false)
            #expect(dictationText != commandText)
        }
    }
}
