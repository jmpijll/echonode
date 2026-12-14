import AppKit
import Foundation

/// Owns the app's long-lived background tasks started at launch:
/// - the periodic recording-reconciliation loop (runs immediately, then every
///   `reconcileInterval` while the app stays open), and
/// - the launch preparation and crash-recovery task (prepares the selected
///   models, then recovers any claimed orphaned recording).
///
/// Holding both tasks explicitly lets termination (`cancel()`) and tests
/// (`cancel()` / `wait()` / `stop()`) tear them down cleanly instead of leaving
/// untracked fire-and-forget tasks running.
@MainActor
final class AppLifecycleTasks {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let defaultReconcileInterval: Duration = .seconds(6 * 60 * 60)

    private let reconcileInterval: Duration
    private let sleep: Sleep
    private var reconciliationTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?

    var hasActiveTasks: Bool {
        reconciliationTask != nil || launchTask != nil
    }

    init(
        reconcileInterval: Duration = AppLifecycleTasks.defaultReconcileInterval,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.reconcileInterval = reconcileInterval
        self.sleep = sleep
    }

    isolated deinit {
        reconciliationTask?.cancel()
        launchTask?.cancel()
    }

    /// Starts the periodic recording reconciliation loop. Replaces any
    /// previously started loop.
    func startReconciliation(_ reconcile: @escaping @MainActor () async -> Void) {
        reconciliationTask?.cancel()
        let interval = reconcileInterval
        let sleep = sleep
        reconciliationTask = Task {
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

    /// Starts the one-shot launch preparation and crash-recovery work.
    /// Replaces any previously started launch task.
    func startLaunchWork(_ work: @escaping @MainActor () async -> Void) {
        launchTask?.cancel()
        launchTask = Task {
            await work()
        }
    }

    /// Cancels both background tasks.
    func cancel() {
        reconciliationTask?.cancel()
        launchTask?.cancel()
    }

    /// Awaits both background tasks and clears their references once done.
    func wait() async {
        let reconciliation = reconciliationTask
        let launch = launchTask
        await reconciliation?.value
        await launch?.value
        if reconciliationTask == reconciliation {
            reconciliationTask = nil
        }
        if launchTask == launch {
            launchTask = nil
        }
    }

    /// Cancels both background tasks and waits for them to finish.
    func stop() async {
        cancel()
        await wait()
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
        // Crash recovery must atomically claim any orphaned spool before hotkey
        // monitoring activates — otherwise a hotkey pressed moments after launch
        // could start a fresh recording (and overwrite `recovery.raw`) before
        // launch recovery claims it.
        let claimedRecording = audioCapture.recovery.claimOrphanedRecording()

        let history = history
        lifecycleTasks.startReconciliation {
            await history.reconcileRecordings()
        }

        modelManager.startMonitoring()
        dictationPrewarmer.startMonitoring()
        commandPrewarmer.startMonitoring()
        dictation.activate()
        commandMode.activate()
        scratchpad.activate()

        let settings = settings
        let modelManager = modelManager
        let dictationPrewarmer = dictationPrewarmer
        let vad = vad
        let vocabularyBoosting = vocabularyBoosting
        let voiceLockModel = voiceLockModel
        let dictation = dictation
        lifecycleTasks.startLaunchWork {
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
            guard !Task.isCancelled else { return }
            if let claimedRecording {
                if prepared {
                    await dictation.recoverPendingRecording(claimedRecording)
                } else {
                    Log.audio.warning(
                        "Skipping launch recovery because the speech engine is not ready; keeping recovery spool for retry"
                    )
                }
            }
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
}
