import Foundation

/// Decides when the updater may interrupt, and holds back what it must not do
/// yet: the consent prompt, scheduled checks, and the relaunch that installs an
/// update. It also commits the app to that relaunch.
///
/// "Quiet" is supplied by the caller: no dictation, Command Mode, file
/// transcription, Meeting Notes or other exclusive phase running, and
/// onboarding finished. Everything held back is released by `resume`, which the
/// caller invokes whenever a phase or onboarding changed, and each hold is
/// released at most once.
@MainActor
final class UpdateDeferral {
    private let isQuiet: () -> Bool
    private let reserveForInstall: () -> Void
    private let releaseInstallReservation: () -> Void
    private var heldConsent: (() -> Void)?
    private var scheduledCheckDeferred = false
    private var postponedInstall: (() -> Void)?
    private var installCommitted = false

    /// - Parameters:
    ///   - reserveForInstall: called once the relaunch to install is certain to
    ///     go ahead, so the caller can refuse anything new until the process ends.
    ///   - releaseInstallReservation: undoes that if the installer fails.
    init(
        isQuiet: @escaping () -> Bool,
        reserveForInstall: @escaping () -> Void = {},
        releaseInstallReservation: @escaping () -> Void = {}
    ) {
        self.isQuiet = isQuiet
        self.reserveForInstall = reserveForInstall
        self.releaseInstallReservation = releaseInstallReservation
    }

    /// Whether the updater's consent prompt is waiting for a quiet moment.
    var isConsentHeld: Bool {
        heldConsent != nil
    }

    /// Shows the consent prompt now if the app is quiet *now*, otherwise keeps
    /// `present` for `resume`. Sparkle decides to ask on its own schedule, so
    /// this is checked at the moment the request arrives, not when the updater
    /// was started.
    func presentConsent(_ present: @escaping () -> Void) {
        guard isQuiet() else {
            heldConsent = present
            return
        }
        heldConsent = nil
        present()
    }

    /// The user asked for the updater (Check for Updates…): a held prompt is
    /// shown at once. Returns whether there was one.
    func presentHeldConsentNow() -> Bool {
        guard let present = heldConsent else { return false }
        heldConsent = nil
        present()
        return true
    }

    /// The held prompt was answered some other way (the Settings toggle).
    func dropHeldConsent() {
        heldConsent = nil
    }

    /// Whether a scheduled (background) check may run now. Every background
    /// check needs the user's standing consent, including one a timer fires just
    /// after automatic checks were turned off. A busy refusal is remembered, so
    /// the check runs once when things go quiet instead of waiting out Sparkle's
    /// whole interval.
    func allowsScheduledCheck(automaticChecksEnabled: Bool) -> Bool {
        guard automaticChecksEnabled else { return false }
        guard isQuiet() else {
            scheduledCheckDeferred = true
            return false
        }
        return true
    }

    /// Whether a scheduled update may take focus. Sparkle only proposes
    /// "immediate focus" when the app was just launched or the Mac was idle.
    func allowsInterruptingAlert(immediateFocus: Bool) -> Bool {
        immediateFocus && isQuiet()
    }

    /// Whether to hold the relaunch that installs an update. `install` is kept
    /// and run once by `resume` when things go quiet. Returning `false` lets
    /// Sparkle relaunch right away, so the app is committed to the install here.
    func postponeRelaunch(_ install: @escaping () -> Void) -> Bool {
        guard !isQuiet() else {
            commitInstall()
            return false
        }
        postponedInstall = install
        return true
    }

    /// The only way out of a committed install, and only on Sparkle's word
    /// (an abort, or the update cycle ending without a relaunch). There is no
    /// timer: Sparkle can still be waiting, for instance for a modal session to
    /// end before it quits the app, and a reservation released too early would let
    /// a dictation be cut off. A stuck reservation is the safe failure.
    ///
    /// The installer is gone without relaunching (it failed, or the update
    /// session ended): the app is not restarting after all. A postponed relaunch
    /// is forgotten too, since its installer no longer exists.
    func installAbandoned() {
        postponedInstall = nil
        guard installCommitted else { return }
        installCommitted = false
        releaseInstallReservation()
    }

    /// Releases what was held back, if the app is quiet now: first the consent
    /// prompt, then the postponed install, then one deferred check. A deferred
    /// check is dropped when automatic checks were turned off in the meantime.
    func resume(automaticChecksEnabled: () -> Bool, checkInBackground: () -> Void) {
        guard isQuiet() else { return }
        if let present = heldConsent {
            heldConsent = nil
            present()
            return
        }
        if let install = postponedInstall {
            postponedInstall = nil
            commitInstall()
            install()
            return
        }
        if scheduledCheckDeferred {
            scheduledCheckDeferred = false
            guard automaticChecksEnabled() else { return }
            checkInBackground()
        }
    }

    private func commitInstall() {
        installCommitted = true
        reserveForInstall()
    }
}

/// What "quiet" means: nothing holds the microphone or an engine (dictation,
/// Command Mode, file transcription and Meeting Notes, voice enrollment and
/// launch recovery all reserve a phase), no Meeting Notes result is still being
/// saved, and onboarding is finished.
nonisolated enum UpdateQuietness {
    static func isQuiet(phase: AppPhase, onboardingComplete: Bool, publishing: Bool = false) -> Bool {
        phase == .idle && onboardingComplete && !publishing
    }
}

/// Whether this process starts the updater at launch. A Debug build only does
/// so when asked, so developing the app never schedules a check or raises the
/// consent prompt on its own.
nonisolated enum UpdaterLaunchPolicy {
    /// Launch argument that starts the updater in a Debug build.
    static let debugArgument = "-EchoNodeStartUpdater"

    static let isDebugBuild: Bool = {
        #if DEBUG
            true
        #else
            false
        #endif
    }()

    static func startsUpdater(isDebugBuild: Bool = isDebugBuild, arguments: [String] = CommandLine.arguments) -> Bool {
        !isDebugBuild || arguments.contains(debugArgument)
    }
}
