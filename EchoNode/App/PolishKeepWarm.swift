import AppKit
import Foundation
import Observation

/// Opt-in model-only retention after dictation. Pressure ownership stays with
/// DictationPrewarmer; this type owns the activity window and idle cadence.
@MainActor final class PolishKeepWarm {
    static let cadence: Duration = .seconds(45)
    static let activityWindow: Duration = .seconds(15 * 60)

    private let model: any PolishModelKeepingWarm
    private let settings: SettingsStore
    private let isIdle: @MainActor () -> Bool
    private let allowsPrewarming: @MainActor () -> Bool
    private let isLowPower: @MainActor () -> Bool
    private let now: @MainActor () -> ContinuousClock.Instant
    private let sleep: @MainActor (Duration) async throws -> Void
    private var task: Task<Void, Never>?
    private var activityID: UUID?
    private var deadline: ContinuousClock.Instant?
    private var nextRefresh: ContinuousClock.Instant?
    private var sleeping = false
    private var screenLocked = false
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var monitoring = false

    init(
        model: any PolishModelKeepingWarm, settings: SettingsStore, isIdle: @escaping @MainActor () -> Bool,
        allowsPrewarming: @escaping @MainActor () -> Bool = DictationPrewarmer.memoryPressureIsNormal,
        isLowPower: @escaping @MainActor () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0, tolerance: .zero) }
    ) {
        self.model = model
        self.settings = settings
        self.isIdle = isIdle
        self.allowsPrewarming = allowsPrewarming
        self.isLowPower = isLowPower
        self.now = now
        self.sleep = sleep
    }

    isolated deinit {
        task?.cancel()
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
        guard task == nil else { return }
        let id = UUID()
        activityID = id
        task = Task { [weak self, sleep] in
            while !Task.isCancelled {
                do { try await sleep(.seconds(1)) } catch { return }
                guard !Task.isCancelled, let self, activityID == id else { return }
                guard eligible, let deadline, now() < deadline else {
                    stop()
                    return
                }
                guard isIdle(), let nextRefresh, now() >= nextRefresh else { continue }
                self.nextRefresh = now().advanced(by: Self.cadence)
                await model.refreshWarmSession(activityID: id)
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
        deadline = nil
        nextRefresh = nil
        guard let id = activityID else { return }
        activityID = nil
        let model = model
        Task { await model.releaseWarmSession(activityID: id) }
    }

    private var eligible: Bool {
        settings.keepPolishReady && settings.cleanupIntensity != .off && !sleeping && !screenLocked
            && !isLowPower() && allowsPrewarming() && model.isAvailable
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
