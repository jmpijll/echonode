@testable import EchoNode
import Testing

@MainActor
struct AppStateTests {
    @Test func startsIdle() {
        #expect(AppState().phase == .idle)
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
