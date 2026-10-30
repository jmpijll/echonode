import AppKit
@testable import EchoNode
import Foundation
import Synchronization
import Testing

private actor WarmRefreshGate {
    var shouldSuspend = false
    var continuation: CheckedContinuation<Void, Never>?
    func suspendNext() {
        shouldSuspend = true
    }

    func waitIfNeeded() async {
        guard shouldSuspend else { return }
        shouldSuspend = false
        await withCheckedContinuation { continuation = $0 }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private final nonisolated class RetainedWarmModel: PolishModelKeepingWarm, DictationModelPrewarming, @unchecked Sendable {
    private struct State {
        var available = true
        var refreshed: [UUID] = []
        var released: [UUID] = []
    }

    let gate = WarmRefreshGate()
    private let state = Mutex(State())
    var isAvailable: Bool {
        state.withLock { $0.available }
    }

    var refreshed: [UUID] {
        state.withLock { $0.refreshed }
    }

    var released: [UUID] {
        state.withLock { $0.released }
    }

    func prewarm(recordingID: UUID) async {}
    func discardPrewarm(recordingID: UUID) async {}
    func setAvailable(_ value: Bool) {
        state.withLock { $0.available = value }
    }

    func refreshWarmSession(activityID: UUID) async {
        state.withLock { $0.refreshed.append(activityID) }
        await gate.waitIfNeeded()
    }

    func releaseWarmSession(activityID: UUID) async {
        state.withLock { $0.released.append(activityID) }
    }
}

@MainActor private final class WarmClock {
    var instant = ContinuousClock.now
    var sleepers: [UUID: CheckedContinuation<Void, any Error>] = [:]
    func sleep(_: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { sleepers[id] = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.sleepers.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }

    func advance(_ seconds: Double) {
        instant = instant.advanced(by: .seconds(seconds))
        let pending = sleepers.values
        sleepers.removeAll()
        for sleeper in pending {
            sleeper.resume()
        }
    }

    func finish() {
        for sleeper in sleepers.values {
            sleeper.resume(throwing: CancellationError())
        }
        sleepers.removeAll()
    }
}

@MainActor struct PolishKeepWarmTests {
    private final class Rig {
        let suite = "test.keep-warm.\(UUID())"
        let settings: SettingsStore
        let model = RetainedWarmModel()
        let clock = WarmClock()
        let center = NotificationCenter()
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        var idle = true
        var normalPressure = true
        var lowPower = false
        lazy var warmer = PolishKeepWarm(
            model: model, settings: settings, isIdle: { [unowned self] in idle },
            allowsPrewarming: { [unowned self] in normalPressure },
            isLowPower: { [unowned self] in lowPower },
            now: { [clock] in clock.instant }, sleep: { [clock] in try await clock.sleep($0) }
        )

        init(enabled: Bool = true) {
            settings = SettingsStore(defaults: UserDefaults(suiteName: suite)!, hasCustomShortcut: { false }, connectedDevices: { [] })
            settings.keepPolishReady = enabled
            warmer.startMonitoring(center: center, workspace: workspace, distributed: distributed)
        }

        isolated deinit {
            warmer.stop()
            clock.finish()
            settings.defaults.removePersistentDomain(forName: suite)
        }
    }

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
        rig.idle = true
        await advance(rig, 1)
        await settle { rig.model.refreshed.count == 2 }
        #expect(Set(rig.model.refreshed).count == 1)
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
            rig.lowPower = true
            rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        case "unavailable":
            rig.model.setAvailable(false)
            await advance(rig, 1)
        case "sleep": rig.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        default: rig.distributed.post(name: .init("com.apple.screenIsLocked"), object: nil)
        }
        await settle { !rig.model.released.isEmpty }
        #expect(rig.model.refreshed.count == 1)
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
        case "power": rig.lowPower = true
        case "unavailable": rig.model.setAvailable(false)
        default: rig.settings.cleanupIntensity = .off
        }
        rig.warmer.completedDictation(intensity: .standard)
        await Task.yield()
        #expect(rig.model.refreshed.isEmpty)
        #expect(rig.clock.sleepers.isEmpty)
    }
}
