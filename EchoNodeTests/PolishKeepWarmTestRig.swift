import AppKit
@testable import EchoNode
import Foundation
import Synchronization

actor KeepWarmTestRefreshGate {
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
        shouldSuspend = false
        continuation?.resume()
        continuation = nil
    }
}

final nonisolated class KeepWarmTestModel: PolishModelKeepingWarm, DictationModelPrewarming, @unchecked Sendable {
    private struct State {
        var available = true
        var refreshed: [UUID] = []
        var released: [UUID] = []
        var recordingPrewarmed: [UUID] = []
        var availabilityChanged: (@Sendable () -> Void)?
    }

    let gate = KeepWarmTestRefreshGate()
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

    var recordingPrewarmed: [UUID] {
        state.withLock { $0.recordingPrewarmed }
    }

    func prewarm(recordingID: UUID) async {
        state.withLock { $0.recordingPrewarmed.append(recordingID) }
    }

    func discardPrewarm(recordingID: UUID) async {}
    func setAvailable(_ value: Bool) {
        let callback = state.withLock {
            $0.available = value
            let callback = $0.availabilityChanged
            $0.availabilityChanged = nil
            return callback
        }
        callback?()
    }

    @MainActor func observeAvailability(_ onChange: @escaping @Sendable () -> Void) {
        state.withLock { $0.availabilityChanged = onChange }
    }

    func refreshWarmSession(activityID: UUID) async {
        state.withLock { $0.refreshed.append(activityID) }
        await gate.waitIfNeeded()
    }

    func releaseWarmSession(activityID: UUID) async {
        state.withLock { $0.released.append(activityID) }
    }
}

@MainActor final class KeepWarmTestClock {
    struct Sleep {
        let duration: Duration
        let tolerance: Duration
    }

    var instant = ContinuousClock.now
    var sleepers: [UUID: (until: ContinuousClock.Instant, continuation: CheckedContinuation<Void, any Error>)] = [:]
    var requests: [Sleep] = []
    func sleep(_ duration: Duration, tolerance: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            requests.append(Sleep(duration: duration, tolerance: tolerance))
            try await withCheckedThrowingContinuation { sleepers[id] = (instant.advanced(by: duration), $0) }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
            }
        }
    }

    func advance(_ seconds: Double) {
        instant = instant.advanced(by: .seconds(seconds))
        for (id, pending) in sleepers where pending.until <= instant {
            sleepers.removeValue(forKey: id)?.continuation.resume()
        }
    }

    func finish() {
        for sleeper in sleepers.values {
            sleeper.continuation.resume(throwing: CancellationError())
        }
        sleepers.removeAll()
    }
}

@MainActor final class KeepWarmTestPowerSource: PowerSourceMonitoring {
    var isOnBattery = false
    private var onChange: (@MainActor () -> Void)?
    func startMonitoring(_ onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    func stopMonitoring() {
        onChange = nil
    }

    func change(onBattery: Bool) {
        isOnBattery = onBattery
        onChange?()
    }
}

@MainActor final class KeepWarmTestRig {
    let suite = "test.keep-warm.\(UUID())"
    let settings: SettingsStore
    let model = KeepWarmTestModel()
    let clock = KeepWarmTestClock()
    let power = KeepWarmTestPowerSource()
    let center = NotificationCenter()
    let workspace = NotificationCenter()
    let distributed = NotificationCenter()
    var idle = true
    var normalPressure = true
    var lowPower = false
    lazy var warmer = PolishKeepWarm(
        model: model, settings: settings, isIdle: { [unowned self] in idle },
        allowsPrewarming: { [unowned self] in normalPressure },
        powerSource: power, isLowPower: { [unowned self] in lowPower },
        now: { [clock] in clock.instant }, sleep: { [clock] in try await clock.sleep($0, tolerance: $1) }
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
