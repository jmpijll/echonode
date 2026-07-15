@testable import EchoNode
import Testing

struct SpeechTrimmingTests {
    @Test func maximumRecordingDurationIsTwentyMinutes() {
        // Regression-proofs the value itself (matches Wispr Flow's own cap,
        // per docs/RESEARCH.md) — the actual auto-stop scheduling lives in
        // DictationCoordinator/CommandModeCoordinator and isn't unit-testable
        // without a real 20-minute wait, same class of side-effecting timer
        // as SystemAudioMuter/HUDPanelController.
        #expect(SpeechTrimming.maximumRecordingDuration == 20 * 60)
    }
}
