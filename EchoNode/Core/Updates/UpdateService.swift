import AppKit
import Foundation
import Observation
import Sparkle

/// The app's one updater, alive for its whole lifetime: Sparkle's updater with
/// its native update windows (ADR 0009).
///
/// Nothing here exists until `start()` runs from the real startup path, so
/// tests and the screenshot run never create a Sparkle object. Whether a
/// scheduled check, the consent prompt or the relaunch to install may interrupt
/// right now is `UpdateDeferral`'s decision; this class only wires it to
/// Sparkle's delegate methods and `UpdateUserDriver`, and publishes what the
/// menu and Settings show.
@MainActor @Observable
final class UpdateService: NSObject {
    /// Sparkle's `canCheckForUpdates`; `false` until the updater has started.
    private(set) var canCheckForUpdates = false
    /// Sparkle's own persisted "automatic checks" choice.
    private(set) var automaticallyChecksForUpdates = false
    /// Whether the updater is running, which is what the Settings control needs.
    private(set) var isRunning = false
    /// A scheduled update was found while it could not be shown without
    /// interrupting; the menu offers it instead.
    private(set) var hasPendingUpdate = false

    @ObservationIgnored private let appState: AppState
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let deferral: UpdateDeferral
    @ObservationIgnored private let startsUpdater: Bool
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var userDriver: UpdateUserDriver?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// - Parameter startsUpdater: `false` keeps the updater off for the whole
    ///   run (a Debug build without `-EchoNodeStartUpdater`).
    init(appState: AppState, settings: SettingsStore, startsUpdater: Bool = UpdaterLaunchPolicy.startsUpdater()) {
        self.appState = appState
        self.settings = settings
        self.startsUpdater = startsUpdater
        deferral = UpdateDeferral(
            isQuiet: { [appState, settings] in
                UpdateQuietness.isQuiet(
                    phase: appState.phase,
                    onboardingComplete: settings.hasCompletedOnboarding,
                    publishing: appState.publicationsInFlight > 0
                )
            },
            reserveForInstall: { [appState] in appState.transition(to: .installingUpdate) },
            releaseInstallReservation: { [appState] in appState.transition(to: .idle) }
        )
        super.init()
    }

    /// Called once from the startup path. Starts the updater. What it may do
    /// while something is running is gated by `UpdateDeferral`.
    func start() {
        guard startsUpdater else {
            Log.app.info("Updater not started in this build")
            return
        }
        appState.observePhase { [weak self] _ in self?.environmentChanged() }
        appState.observePublicationsEnding { [weak self] in self?.environmentChanged() }
        trackOnboarding()
        startUpdater()
    }

    /// The menu item's action. A user's explicit request is never deferred.
    func checkForUpdates() {
        guard let updater else { return }
        NSApp.activate()
        updater.checkForUpdates()
    }

    func setAutomaticallyChecks(_ value: Bool) {
        guard let updater else { return }
        // A consent prompt still waiting for a quiet moment is answered by this
        // choice instead of asking again afterwards.
        if userDriver?.answerHeldRequest(automaticChecks: value) != true {
            updater.automaticallyChecksForUpdates = value
        }
        automaticallyChecksForUpdates = value
    }

    private func environmentChanged() {
        deferral.resume(
            automaticChecksEnabled: { [weak self] in self?.updater?.automaticallyChecksForUpdates == true },
            checkInBackground: { [weak self] in self?.updater?.checkForUpdatesInBackground() }
        )
    }

    /// Onboarding finishing is a settings change, not a phase change.
    private func trackOnboarding() {
        guard !settings.hasCompletedOnboarding else { return }
        withObservationTracking {
            _ = settings.hasCompletedOnboarding
        } onChange: { [weak self] in
            // `onChange` runs before the value changes; hop to read the new one.
            Task { @MainActor in
                self?.environmentChanged()
                self?.trackOnboarding()
            }
        }
    }

    private func startUpdater() {
        let driver = UpdateUserDriver(hostBundle: .main, delegate: self, deferral: deferral)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor in self?.canCheckForUpdates = value }
            },
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor in self?.automaticallyChecksForUpdates = value }
            }
        ]
        do {
            try updater.start()
        } catch {
            observations = []
            Log.app.error("Updater did not start: \(error.localizedDescription, privacy: .public)")
            return
        }
        userDriver = driver
        self.updater = updater
        isRunning = true
        Log.app.info("Updater started")
    }
}

extension UpdateService: SPUUpdaterDelegate {
    /// Background checks need standing consent and a quiet moment; the user's
    /// own request needs neither. Sparkle's timer can fire just after automatic
    /// checks were turned off, so consent is read here for every background check.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updatesInBackground,
              !deferral.allowsScheduledCheck(automaticChecksEnabled: updater.automaticallyChecksForUpdates)
        else { return }
        throw UpdateDeferredError()
    }

    /// The relaunch that installs an update waits while something is running,
    /// and resumes once, when the app goes idle. Sparkle asks only when the
    /// user chose "Install and Relaunch"; an install on quit never reaches here.
    func updater(
        _: SPUUpdater, shouldPostponeRelaunchForUpdate _: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        deferral.postponeRelaunch(installHandler)
    }

    /// The installer failed after the app had committed to restarting.
    func updater(_: SPUUpdater, didAbortWithError _: any Error) {
        deferral.installAbandoned()
    }

    /// The update session ended without relaunching (cancelled, failed, or no
    /// update): nothing is installing any more. A successful install ends the
    /// process instead of finishing the cycle.
    func updater(_: SPUUpdater, didFinishUpdateCycleFor _: SPUUpdateCheck, error _: (any Error)?) {
        deferral.installAbandoned()
    }
}

extension UpdateService: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    /// A scheduled update is only put in the user's face when the app was just
    /// launched or the Mac was idle, and nothing is running. Otherwise it waits
    /// behind the menu item.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        deferral.allowsInterruptingAlert(immediateFocus: immediateFocus)
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate _: SUAppcastItem, state _: SPUUserUpdateState) {
        hasPendingUpdate = !handleShowingUpdate
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate _: SUAppcastItem) {
        hasPendingUpdate = false
    }

    func standardUserDriverWillFinishUpdateSession() {
        hasPendingUpdate = false
    }
}

/// Thrown from `mayPerform` to hold a scheduled check back.
private struct UpdateDeferredError: LocalizedError {
    var errorDescription: String? {
        "Scheduled update checks are off, or EchoNode is busy and the check waits for a quiet moment."
    }
}
