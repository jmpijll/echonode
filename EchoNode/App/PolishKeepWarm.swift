import AppKit
import Foundation
import Observation

/// Opt-in model-only retention after dictation. Pressure ownership stays with
/// DictationPrewarmer; this type owns the activity window and idle cadence.
@MainActor final class PolishKeepWarm {
    static let cadence: Duration = .seconds(45)
    static let timerTolerance: Duration = .seconds(5)
    static let recordingQuietWindow: Duration = .seconds(10)
    private static let busyRetry: Duration = .seconds(5)
    static let activityWindow: Duration = .seconds(15 * 60)

    private let model: any PolishModelKeepingWarm
    private let settings: SettingsStore
    private let isIdle: @MainActor () -> Bool
    private let allowsPrewarming: @MainActor () -> Bool
    private let powerSource: any PowerSourceMonitoring
    private let isLowPower: @MainActor () -> Bool
    private let now: @MainActor () -> ContinuousClock.Instant
    private let sleep: @MainActor (Duration, Duration) async throws -> Void
    private var task: Task<Void, Never>?
    private var isRefreshing = false
    private var activityID: UUID?
    private var deadline: ContinuousClock.Instant?
    private var nextRefresh: ContinuousClock.Instant?
    private var lastRefresh: ContinuousClock.Instant?
    private var sleeping = false
    private var screenLocked = false
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var monitoring = false

    init(
        model: any PolishModelKeepingWarm, settings: SettingsStore, isIdle: @escaping @MainActor () -> Bool,
        allowsPrewarming: @escaping @MainActor () -> Bool = DictationPrewarmer.memoryPressureIsNormal,
        powerSource: any PowerSourceMonitoring = SystemPowerSource(),
        isLowPower: @escaping @MainActor () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @MainActor (Duration, Duration) async throws -> Void = { try await Task.sleep(for: $0, tolerance: $1) }
    ) {
        self.model = model
        self.settings = settings
        self.isIdle = isIdle
        self.allowsPrewarming = allowsPrewarming
        self.powerSource = powerSource
        self.isLowPower = isLowPower
        self.now = now
        self.sleep = sleep
    }

    isolated deinit {
        task?.cancel()
        powerSource.stopMonitoring()
        for (center, token) in observations {
            center.removeObserver(token)
        }
        if let id = activityID {
            let model = model
            Task { await model.releaseWarmSession(activityID: id) }
        }
    }

    func startMonitoring(
        center: NotificationCenter = .default,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        distributed: NotificationCenter = DistributedNotificationCenter.default()
    ) {
        guard !monitoring else { return }
        monitoring = true
        observeSettings()
        observeAvailability()
        powerSource.startMonitoring { [weak self] in self?.conditionsChanged() }
        observe(center, name: .NSProcessInfoPowerStateDidChange) { $0.conditionsChanged() }
        observe(workspace, name: NSWorkspace.willSleepNotification) { $0.sleepChanged(true) }
        observe(workspace, name: NSWorkspace.didWakeNotification) { $0.sleepChanged(false) }
        observe(distributed, name: .init("com.apple.screenIsLocked")) { $0.lockChanged(true) }
        observe(distributed, name: .init("com.apple.screenIsUnlocked")) { $0.lockChanged(false) }
    }

    /// Only a completed dictation can open or extend the window. Turning the
    /// toggle on, wake and unlock never warm the model by themselves.
    func completedDictation(intensity: CleanupIntensity) {
        guard intensity != .off, eligible else { return }
        deadline = now().advanced(by: Self.activityWindow)
        // The completed polish just used the model. Avoid an immediate extra
        // load alongside its response, as in the guarded recording-start path.
        nextRefresh = now().advanced(by: Self.cadence)
        guard !isRefreshing else { return }
        task?.cancel()
        let id = activityID ?? UUID()
        activityID = id
        schedule(activityID: id)
    }

    private func schedule(activityID id: UUID) {
        task = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard let delay = self?.sleepDuration else { return }
                do { try await sleep(delay, Self.timerTolerance) } catch { return }
                guard !Task.isCancelled, let self, activityID == id else { return }
                guard eligible, let deadline, now() < deadline else {
                    stop()
                    return
                }
                guard isIdle(), let nextRefresh, now() >= nextRefresh else { continue }
                self.nextRefresh = now().advanced(by: Self.cadence)
                lastRefresh = now()
                isRefreshing = true
                await model.refreshWarmSession(activityID: id)
                if activityID == id {
                    isRefreshing = false
                }
                // A stop can cross the model actor while this call is queued.
                if Task.isCancelled || activityID != id {
                    await model.releaseWarmSession(activityID: id)
                }
            }
        }
    }

    func conditionsChanged() {
        if !eligible {
            stop()
        }
    }

    /// A recent idle hint replaces the recording hint; it must not start a
    /// second load while the first is still settling. The SDK cannot recall an
    /// issued hint. Generation continues to use its own fresh session.
    func recordingStarted() -> Bool {
        guard let id = activityID else { return true }
        let current = now()
        guard eligible, let deadline, current < deadline else {
            stop()
            return true
        }
        let recent = lastRefresh.map { current < $0.advanced(by: Self.recordingQuietWindow) } ?? false
        let deferred = max(nextRefresh ?? current, current.advanced(by: Self.recordingQuietWindow))
        if nextRefresh != deferred {
            nextRefresh = deferred
            if !isRefreshing {
                task?.cancel()
                schedule(activityID: id)
            }
        }
        return !recent && !isRefreshing
    }

    private func sleepChanged(_ value: Bool) {
        sleeping = value
        if value {
            stop()
        }
    }

    private func lockChanged(_ value: Bool) {
        screenLocked = value
        if value {
            stop()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRefreshing = false
        deadline = nil
        nextRefresh = nil
        lastRefresh = nil
        guard let id = activityID else { return }
        activityID = nil
        let model = model
        Task { await model.releaseWarmSession(activityID: id) }
    }

    private var eligible: Bool {
        settings.keepPolishReady && settings.cleanupIntensity != .off && !sleeping && !screenLocked
            && !(isLowPower() && powerSource.isOnBattery) && allowsPrewarming() && model.isAvailable
    }

    /// A busy app retries on a coalescible five-second timer. A late wake-up
    /// checks the absolute deadline before doing any model work.
    private var sleepDuration: Duration? {
        guard let deadline, let nextRefresh else { return nil }
        let current = now()
        let target = min(deadline, nextRefresh)
        if current < target {
            return current.duration(to: target)
        }
        return max(.zero, min(Self.busyRetry, current.duration(to: deadline)))
    }

    private func observeAvailability() {
        model.observeAvailability { [weak self] in
            Task { @MainActor [weak self] in
                self?.conditionsChanged()
                self?.observeAvailability()
            }
        }
    }

    private func observeSettings() {
        withObservationTracking {
            _ = settings.keepPolishReady
            _ = settings.cleanupIntensity
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.stop()
                self?.observeSettings()
            }
        }
    }

    private func observe(
        _ center: NotificationCenter,
        name: Notification.Name,
        action: @escaping @MainActor @Sendable (PolishKeepWarm) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in
                if let self {
                    action(self)
                }
            }
        }
        observations.append((center, token))
    }
}
