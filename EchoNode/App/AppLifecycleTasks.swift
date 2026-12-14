import AppKit
import Foundation

/// Owns the app's long-lived background tasks started at launch:
/// - the periodic recording-reconciliation loop (runs immediately, then every
///   `reconcileInterval` while the app stays open), and
/// - the launch preparation and crash-recovery task (prepares the selected
///   models, then recovers any claimed orphaned recordings).
///
/// Retains every started task — including cancelled/replaced ones still
/// unwinding — so termination (`cancel()`) and tests (`wait()` / `stop()`)
/// can join every task cleanly without orphaning in-flight work.
@MainActor
final class AppLifecycleTasks {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let defaultReconcileInterval: Duration = .seconds(6 * 60 * 60)

    private let reconcileInterval: Duration
    private let sleep: Sleep
    private var currentReconciliationID: UUID?
    private var currentLaunchID: UUID?
    private var tasks: [UUID: Task<Void, Never>] = [:]

    var hasActiveTasks: Bool {
        !tasks.isEmpty
    }

    init(
        reconcileInterval: Duration = AppLifecycleTasks.defaultReconcileInterval,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.reconcileInterval = reconcileInterval
        self.sleep = sleep
    }

    isolated deinit {
        cancel()
    }

    /// Starts the periodic recording reconciliation loop. Cancels any prior
    /// loop while keeping it tracked until it finishes unwinding.
    func startReconciliation(_ reconcile: @escaping @MainActor () async -> Void) {
        if let previous = currentReconciliationID {
            tasks[previous]?.cancel()
        }
        let id = UUID()
        currentReconciliationID = id
        let interval = reconcileInterval
        let sleep = sleep
        tasks[id] = Task { [weak self] in
            defer { self?.finishTask(id) }
            while !Task.isCancelled {
                await reconcile()
                guard !Task.isCancelled else { break }
                do {
                    try await sleep(interval)
                } catch {
                    break
                }
            }
        }
    }

    /// Starts the one-shot launch preparation and crash-recovery work. Cancels
    /// any prior launch task while keeping it tracked until it finishes, and
    /// skips invoking `work` if already cancelled before the task starts.
    func startLaunchWork(_ work: @escaping @MainActor () async -> Void) {
        if let previous = currentLaunchID {
            tasks[previous]?.cancel()
        }
        let id = UUID()
        currentLaunchID = id
        tasks[id] = Task { [weak self] in
            defer { self?.finishTask(id) }
            guard !Task.isCancelled else { return }
            await work()
        }
    }

    /// Cancels all tracked background tasks.
    func cancel() {
        for task in tasks.values {
            task.cancel()
        }
    }

    /// Awaits every tracked background task (including cancelled/replaced ones
    /// still unwinding) until none remain active.
    func wait() async {
        while !tasks.isEmpty {
            let pending = Array(tasks.values)
            for task in pending {
                await task.value
            }
        }
    }

    /// Cancels all tracked background tasks and waits for them to finish.
    func stop() async {
        cancel()
        await wait()
    }

    private func finishTask(_ id: UUID) {
        tasks[id] = nil
        if currentReconciliationID == id {
            currentReconciliationID = nil
        }
        if currentLaunchID == id {
            currentLaunchID = nil
        }
    }
}

extension AppDependencies {
    func startServices() {
        activateAndKickOffLaunchTasks()
        if settings.hasCompletedOnboarding, settings.onboardingPointerPending {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.onboardingPointerRetry.attempt()
            }
        }
    }

    /// The HUD is a bare panel outside any scene, so its Settings/History menu
    /// items ask the menu bar icon (inside the scene) to open Settings.
    func wireHUDMenu(_ hud: HUDPanelController) {
        hud.onOpenSettings = { NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil) }
        hud.onOpenMicrophoneSettings = { [weak self] in
            self?.selectedSettingsTab = .general
            self?.microphoneSectionRequest.request()
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
        }
        hud.lastDictationText = { [weak self] in self?.history.latestText() }
        hud.onOpenHistory = { [weak self] in
            self?.selectedSettingsTab = .library
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
        }
    }

    /// Starts monitoring, hotkey activation, and background launch tasks once
    /// at the end of app construction.
    func activateAndKickOffLaunchTasks() {
        // Crash recovery must atomically claim every orphaned spool before
        // hotkey monitoring activates — otherwise a hotkey pressed moments
        // after launch could overwrite `recovery.raw` before launch recovery
        // claims it.
        let claimedRecordings = audioCapture.recovery.claimOrphanedRecordings()

        if !isUsingVolatileStorage {
            let history = history
            lifecycleTasks.startReconciliation {
                await history.reconcileRecordings()
            }
        }

        modelManager.startMonitoring()
        dictationPrewarmer.startMonitoring()
        commandPrewarmer.startMonitoring()
        dictation.activate()
        commandMode.activate()
        scratchpad.activate()

        lifecycleTasks.startLaunchWork { [weak self] in
            await self?.runLaunchPreparation(claimedRecordings: claimedRecordings)
        }

        let lifecycleTasks = lifecycleTasks
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                lifecycleTasks.cancel()
            }
        }

        Self.setShared(self)
    }

    private func runLaunchPreparation(claimedRecordings: [RecordingRecovery.ClaimedRecording]) async {
        let engine = settings.transcriptionEngine
        let prepared = await modelManager.prepare(engine)
        guard !Task.isCancelled else { return }
        if prepared, !engine.isStreaming {
            dictationPrewarmer.preloadVAD(vad, whisperMode: settings.whisperModeEnabled)
        }
        if settings.vocabularyBoostingEnabled {
            await vocabularyBoosting.prepare()
        }
        guard !Task.isCancelled else { return }
        if settings.voiceLockEnabled {
            await voiceLockModel.prepare()
        }
        guard !Task.isCancelled, !claimedRecordings.isEmpty else { return }
        guard prepared else {
            Log.audio.warning(
                "Skipping launch recovery because the speech engine is not ready; keeping recovery spool for retry"
            )
            return
        }
        for claimed in claimedRecordings {
            guard !Task.isCancelled else { break }
            await dictation.recoverPendingRecording(claimed)
        }
    }
}
