@testable import EchoNode
import Foundation
import Testing

@MainActor struct PolishKeepWarmRecordingTests {
    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 1000 {
            if condition() {
                return
            }
            await Task.yield()
        }
        Issue.record("Recording prewarm did not reach expected state")
    }

    private func firstRefresh(_ rig: KeepWarmTestRig) async {
        rig.warmer.completedDictation(intensity: .standard)
        await settle { !rig.clock.sleepers.isEmpty }
        rig.clock.advance(45)
        await settle { rig.model.refreshed.count == 1 }
    }

    @Test func recentRefreshReplacesRecordingHintUntilQuietWindowEnds() async {
        let rig = KeepWarmTestRig()
        let state = AppState()
        let prewarmer = DictationPrewarmer(
            appState: state, polisher: rig.model, keepWarm: rig.warmer, allowsPrewarming: { true }
        )
        await firstRefresh(rig)
        await settle { rig.clock.requests.count == 2 }
        rig.idle = false
        prewarmer.beginRecording(intensity: .standard)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.recordingPrewarmed.isEmpty)
        #expect(rig.model.released.isEmpty)
        rig.clock.advance(9)
        prewarmer.beginRecording(intensity: .standard)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.recordingPrewarmed.isEmpty)
        rig.clock.advance(1)
        prewarmer.beginRecording(intensity: .standard)
        await settle { rig.model.recordingPrewarmed.count == 1 }
        #expect(rig.model.refreshed.count == 1)
    }

    @Test func canceledRecordingDefersNextHintWithoutIntermediateWakeups() async {
        let rig = KeepWarmTestRig()
        rig.warmer.completedDictation(intensity: .standard)
        await settle { rig.clock.requests.count == 1 }
        rig.clock.advance(44)
        rig.idle = false
        #expect(rig.warmer.recordingStarted())
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.clock.requests.last?.duration == .seconds(10))
        #expect(rig.clock.requests.last?.tolerance == PolishKeepWarm.timerTolerance)
        rig.clock.advance(1)
        rig.idle = true
        rig.clock.advance(8)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.clock.requests.count == 2)
        #expect(rig.model.refreshed.isEmpty)
        rig.clock.advance(1)
        await settle { rig.model.refreshed.count == 1 }
    }

    @Test func queuedRefreshPreventsASecondRecordingHint() async {
        let rig = KeepWarmTestRig()
        await rig.model.gate.suspendNext()
        await firstRefresh(rig)
        rig.idle = false
        #expect(!rig.warmer.recordingStarted())
        await rig.model.gate.resume()
        await settle { rig.clock.requests.count == 2 }
        rig.clock.advance(45)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.refreshed.count == 1)
    }

    @Test func offKeepsRecordingPrewarmAndStartsNoRetentionTimer() async {
        let rig = KeepWarmTestRig(enabled: false)
        let state = AppState()
        let prewarmer = DictationPrewarmer(
            appState: state, polisher: rig.model, keepWarm: rig.warmer, allowsPrewarming: { true }
        )
        rig.warmer.completedDictation(intensity: .standard)
        prewarmer.beginRecording(intensity: .standard)
        await settle { rig.model.recordingPrewarmed.count == 1 }
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.requests.isEmpty)
    }

    @Test func stoppingClearsSuppressionOfRecordingHint() async {
        let rig = KeepWarmTestRig()
        await firstRefresh(rig)
        rig.warmer.stop()
        #expect(rig.warmer.recordingStarted())
    }

    @Test func recordingDeferralDoesNotExtendActivityExpiry() async {
        let rig = KeepWarmTestRig()
        rig.warmer.completedDictation(intensity: .standard)
        await settle { rig.clock.requests.count == 1 }
        rig.clock.advance(899)
        #expect(rig.warmer.recordingStarted())
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.clock.requests.last?.duration == .seconds(1))
        rig.clock.advance(1)
        await settle { !rig.model.released.isEmpty }
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.sleepers.isEmpty)
    }
}
