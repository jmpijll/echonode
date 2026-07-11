@testable import EchoNode
import Testing

struct AppPhaseTests {
    @Test func happyPathIsAllowed() {
        #expect(AppPhase.idle.canTransition(to: .recording))
        #expect(AppPhase.recording.canTransition(to: .transcribing))
        #expect(AppPhase.transcribing.canTransition(to: .inserting))
        #expect(AppPhase.inserting.canTransition(to: .idle))
    }

    @Test func abortsBackToIdleAreAllowed() {
        #expect(AppPhase.recording.canTransition(to: .idle), "cancelled hold must return to idle")
        #expect(AppPhase.transcribing.canTransition(to: .idle), "empty transcript / engine failure must return to idle")
    }

    @Test(arguments: AppPhase.allCases)
    func selfTransitionsAreRejected(phase: AppPhase) {
        #expect(!phase.canTransition(to: phase))
    }

    @Test func skippingPhasesIsRejected() {
        #expect(!AppPhase.idle.canTransition(to: .transcribing))
        #expect(!AppPhase.idle.canTransition(to: .inserting))
        #expect(!AppPhase.recording.canTransition(to: .inserting))
    }

    @Test func movingBackwardsIsRejected() {
        #expect(!AppPhase.transcribing.canTransition(to: .recording))
        #expect(!AppPhase.inserting.canTransition(to: .transcribing))
        #expect(!AppPhase.inserting.canTransition(to: .recording))
    }

    @Test(arguments: AppPhase.allCases)
    func displayNamesAreNonEmpty(phase: AppPhase) {
        #expect(!phase.displayName.isEmpty)
    }
}
