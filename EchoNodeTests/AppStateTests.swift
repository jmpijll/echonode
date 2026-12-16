@testable import EchoNode
import os
import Testing

/// A one-shot async signal, so a test releases a waiting caller at an exact
/// point instead of sleeping for a guess at how long it needs.
private final class AsyncSignal: @unchecked Sendable {
    private struct State {
        var signaled = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func signal() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.signaled = true
            let pending = state.waiters
            state.waiters = []
            return pending
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let alreadySignaled = state.withLock { state -> Bool in
                if state.signaled {
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if alreadySignaled {
                continuation.resume()
            }
        }
    }
}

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
        for phase in [AppPhase.enrollingVoice, .recoveringRecording, .installingUpdate] {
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
        #expect(AppPhase.installingUpdate.captureReservation == .updateInstall)
        for phase in AppPhase.allCases where ![.enrollingVoice, .recoveringRecording, .installingUpdate].contains(phase) {
            #expect(phase.captureReservation == nil)
        }
    }

    @Test func recoveryWaitsForIdleInsteadOfOverlappingLiveWork() async {
        let state = AppState()
        state.transition(to: .recording)

        let waiterReachedItsPoll = AsyncSignal()
        let releaseWaiter = AsyncSignal()
        state.pollWaitForTesting = { _ in
            waiterReachedItsPoll.signal()
            await releaseWaiter.wait()
        }

        let entered = Task { await state.enterWhenIdle(.recoveringRecording) }
        await waiterReachedItsPoll.wait()
        #expect(state.phase == .recording, "live dictation is never displaced")

        state.transition(to: .idle)
        releaseWaiter.signal()
        #expect(await entered.value)
        #expect(state.phase == .recoveringRecording)
        #expect(!state.transition(to: .recording), "a hotkey during recovery is refused")
    }

    @Test func aCancelledWaiterReturnsFalseAndLeavesTheOtherPhaseAlone() async {
        let state = AppState()
        state.transition(to: .recording)

        let waiterReachedItsPoll = AsyncSignal()
        let releaseWaiter = AsyncSignal()
        state.pollWaitForTesting = { _ in
            waiterReachedItsPoll.signal()
            await releaseWaiter.wait()
        }

        let waiter = Task { await state.enterWhenIdle(.recoveringRecording) }
        await waiterReachedItsPoll.wait()
        waiter.cancel()
        releaseWaiter.signal()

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
