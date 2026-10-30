import AppKit
@testable import EchoNode
import Foundation
import Testing

@MainActor struct PolishKeepWarmTests {
    private typealias Rig = KeepWarmTestRig

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 1000 {
            if condition() {
                return
            }
            await Task.yield()
        }
        Issue.record("Keep-warm did not reach expected state")
    }

    private func advance(_ rig: Rig, _ seconds: Double) async {
        await settle { !rig.clock.sleepers.isEmpty }
        rig.clock.advance(seconds)
        await Task.yield()
    }

    @Test func defaultsOffAndPersistsOptIn() {
        let rig = Rig(enabled: false)
        rig.settings.defaults.removeObject(forKey: SettingsStore.Keys.keepPolishReady)
        #expect(!SettingsStore(defaults: rig.settings.defaults, hasCustomShortcut: { false }, connectedDevices: { [] }).keepPolishReady)
        rig.settings.keepPolishReady = true
        #expect(SettingsStore(defaults: rig.settings.defaults, hasCustomShortcut: { false }, connectedDevices: { [] }).keepPolishReady)
    }

    @Test func noWorkWhenOffOrWithoutCompletedActivity() async {
        let rig = Rig(enabled: false)
        rig.warmer.completedDictation(intensity: .standard)
        #expect(rig.clock.sleepers.isEmpty)
        rig.settings.keepPolishReady = true
        await Task.yield()
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.sleepers.isEmpty)
        rig.warmer.completedDictation(intensity: .off)
        #expect(rig.clock.sleepers.isEmpty)
    }

    @Test func refreshesOneIdentityAt45SecondsAndSkipsBusyTicks() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 44)
        #expect(rig.model.refreshed.isEmpty)
        await advance(rig, 1)
        await settle { rig.model.refreshed.count == 1 }
        rig.idle = false
        await advance(rig, 45)
        #expect(rig.model.refreshed.count == 1)
        await settle { rig.clock.requests.last?.duration == .seconds(5) }
        rig.idle = true
        await advance(rig, 5)
        await settle { rig.model.refreshed.count == 2 }
        #expect(Set(rig.model.refreshed).count == 1)
    }

    @Test func sleepsUntilEachRefreshWithToleranceAndNoIntermediateWakeups() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await settle { rig.clock.requests.count == 1 }
        #expect(rig.clock.requests[0].duration == .seconds(45))
        #expect(rig.clock.requests[0].tolerance >= .seconds(3))
        rig.clock.advance(44)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.clock.requests.count == 1)
        #expect(rig.model.refreshed.isEmpty)
        rig.clock.advance(1)
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.model.refreshed.count == 1)
        #expect(rig.clock.requests[1].duration == .seconds(45))
        rig.clock.advance(44)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.clock.requests.count == 2)
    }

    @Test func completedActivityReschedulesSleepWithoutAnEarlyWake() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await settle { rig.clock.requests.count == 1 }
        rig.clock.advance(20)
        rig.warmer.completedDictation(intensity: .standard)
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.clock.requests[1].duration == .seconds(45))
        rig.clock.advance(25)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.requests.count == 2)
        rig.clock.advance(20)
        await settle { rig.model.refreshed.count == 1 }
    }

    @Test func pressureEventReleasesWhileAsleepWithoutWaitingForRefresh() async {
        let rig = Rig()
        let prewarmer = DictationPrewarmer(appState: AppState(), polisher: rig.model, keepWarm: rig.warmer)
        prewarmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.clock.requests.count == 2 }
        let instant = rig.clock.instant
        // Keep the sampled predicate normal: this must be the event path.
        prewarmer.memoryPressureChanged()
        await settle { !rig.model.released.isEmpty }
        #expect(rig.clock.instant == instant)
        #expect(rig.clock.requests.count == 2)
        #expect(rig.model.refreshed.count == 1)
    }

    @Test func windowExpiresAtBoundaryAndDelayedTicksNeverCatchUp() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 600)
        await settle { rig.model.refreshed.count == 1 }
        await advance(rig, 300)
        await settle { !rig.model.released.isEmpty }
        #expect(rig.model.refreshed.count == 1)
        #expect(rig.clock.sleepers.isEmpty)
    }

    @Test func expirySchedulesEarlierThanTheNextRefresh() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 885)
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.clock.requests[1].duration == .seconds(15))
        await advance(rig, 15)
        await settle { !rig.model.released.isEmpty }
        #expect(rig.model.refreshed.count == 1)
    }

    @Test func completedActivityExtendsWindowWithoutReplacingSession() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
        await advance(rig, 850)
        await settle { rig.model.refreshed.count == 2 }
        rig.warmer.completedDictation(intensity: .light)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 3 }
        #expect(Set(rig.model.refreshed).count == 1)
        #expect(rig.model.released.isEmpty)
        await advance(rig, 855)
        await settle { !rig.model.released.isEmpty }
    }

    @Test(arguments: ["toggle", "polish", "pressure", "power", "unavailable", "sleep", "lock"])
    func stopsAndReleasesForEveryCondition(condition: String) async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
        switch condition {
        case "toggle": rig.settings.keepPolishReady = false
        case "polish": rig.settings.cleanupIntensity = .off
        case "pressure":
            rig.normalPressure = false
            let prewarmer = DictationPrewarmer(appState: AppState(), polisher: rig.model, keepWarm: rig.warmer)
            prewarmer.memoryPressureChanged()
        case "power":
            rig.power.isOnBattery = true
            rig.lowPower = true
            rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        case "unavailable":
            rig.model.setAvailable(false)
        case "sleep": rig.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        default: rig.distributed.post(name: .init("com.apple.screenIsLocked"), object: nil)
        }
        await settle { !rig.model.released.isEmpty }
        #expect(rig.model.refreshed.count == 1)
    }

    @Test(arguments: [false, true])
    func acAllowsOptInRegardlessOfLowPowerMode(lowPower: Bool) async {
        let rig = Rig()
        rig.lowPower = lowPower
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
        rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.released.isEmpty)
    }

    @Test func unpluggingInLowPowerModeStopsImmediatelyAndACRequiresNewActivity() async {
        let rig = Rig()
        rig.lowPower = true
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.clock.requests.count == 2 }
        rig.power.change(onBattery: true)
        await settle { !rig.model.released.isEmpty }
        await settle { rig.clock.sleepers.isEmpty }
        rig.warmer.completedDictation(intensity: .standard)
        #expect(rig.clock.sleepers.isEmpty)
        rig.power.change(onBattery: false)
        #expect(rig.clock.sleepers.isEmpty)
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 2 }
    }

    @Test func batteryWithoutLowPowerModeRemainsEligible() async {
        let rig = Rig()
        rig.power.change(onBattery: true)
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.clock.requests.count == 2 }
        #expect(rig.model.released.isEmpty)
        rig.lowPower = true
        rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        await settle { !rig.model.released.isEmpty }
    }

    @Test func wakeAndUnlockDoNotRestartExpiredActivity() async {
        let rig = Rig()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
        rig.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        await settle { !rig.model.released.isEmpty }
        await settle { rig.clock.sleepers.isEmpty }
        rig.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        rig.distributed.post(name: .init("com.apple.screenIsUnlocked"), object: nil)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.refreshed.count == 1)
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 2 }
        #expect(rig.model.refreshed.first != rig.model.refreshed.last)
    }

    @Test func wakeDoesNotClearScreenLock() async {
        let rig = Rig()
        rig.distributed.post(name: .init("com.apple.screenIsLocked"), object: nil)
        rig.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        rig.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        rig.warmer.completedDictation(intensity: .standard)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.sleepers.isEmpty)
        rig.distributed.post(name: .init("com.apple.screenIsUnlocked"), object: nil)
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
    }

    @Test func lateCancellationReleasesOnlyTheOldActivity() async throws {
        let rig = Rig()
        await rig.model.gate.suspendNext()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 1 }
        let old = try #require(rig.model.refreshed.first)
        rig.warmer.stop()
        rig.warmer.completedDictation(intensity: .standard)
        await advance(rig, 45)
        await settle { rig.model.refreshed.count == 2 }
        let new = try #require(rig.model.refreshed.last)
        #expect(old != new)
        await rig.model.gate.resume()
        await settle { rig.model.released.filter { $0 == old }.count == 2 }
        #expect(!rig.model.released.contains(new))
    }

    @Test(arguments: ["pressure", "power", "unavailable", "polish"])
    func startsNoWorkUnderExistingStopConditions(condition: String) async {
        let rig = Rig()
        switch condition {
        case "pressure": rig.normalPressure = false
        case "power":
            rig.power.isOnBattery = true
            rig.lowPower = true
        case "unavailable": rig.model.setAvailable(false)
        default: rig.settings.cleanupIntensity = .off
        }
        rig.warmer.completedDictation(intensity: .standard)
        await Task.yield()
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.sleepers.isEmpty)
    }
}
