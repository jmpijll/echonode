@testable import EchoNode
import Testing

struct MenuBarIconStateTests {
    @Test func recordingWinsOverMissingPermissions() {
        #expect(MenuBarIconState(phase: .recording, permissionsGranted: false) == .recording)
        #expect(MenuBarIconState(phase: .recording, permissionsGranted: true) == .recording)
    }

    @Test func idleReflectsPermissions() {
        #expect(MenuBarIconState(phase: .idle, permissionsGranted: true) == .idle)
        #expect(MenuBarIconState(phase: .idle, permissionsGranted: false) == .needsAttention)
    }

    @Test func voiceEnrollmentShowsTheLiveMicrophone() {
        #expect(MenuBarIconState(phase: .enrollingVoice, permissionsGranted: true) == .recording)
        #expect(MenuBarIconState(phase: .enrollingVoice, permissionsGranted: false) == .recording)
    }

    @Test func everyOtherPhaseIsProcessing() {
        for phase in AppPhase.allCases where phase != .idle && phase != .recording && phase != .enrollingVoice {
            #expect(MenuBarIconState(phase: phase, permissionsGranted: true) == .processing)
            #expect(MenuBarIconState(phase: phase, permissionsGranted: false) == .processing)
        }
    }

    @Test func statesHaveDistinctSymbolsAndLabels() {
        let states: [MenuBarIconState] = [.idle, .recording, .processing, .needsAttention]
        #expect(Set(states.map(\.symbolName)).count == states.count)
        #expect(Set(states.map(\.accessibilityLabel)).count == states.count)
    }
}
