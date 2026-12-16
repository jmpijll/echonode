@testable import EchoNode
import Testing

@MainActor
struct UpdateDeferralTests {
    /// A deferral over a quiet flag the test flips; counts what `resume` released.
    private final class Rig {
        var quiet = false
        var automaticChecks = true
        var checks = 0
        var reservations = 0
        var releases = 0
        private(set) var deferral: UpdateDeferral!

        init() {
            deferral = UpdateDeferral(
                isQuiet: { [unowned self] in quiet },
                reserveForInstall: { [unowned self] in reservations += 1 },
                releaseInstallReservation: { [unowned self] in releases += 1 }
            )
        }

        func setQuiet(_ value: Bool) {
            quiet = value
        }

        func resume() {
            deferral.resume(automaticChecksEnabled: { automaticChecks }, checkInBackground: { checks += 1 })
        }
    }

    // MARK: - The consent prompt

    @Test func theConsentPromptShowsAtOnceWhenQuietAtThatMoment() {
        let rig = Rig()
        rig.setQuiet(true)
        var shown = 0
        rig.deferral.presentConsent { shown += 1 }
        #expect(shown == 1)
        #expect(!rig.deferral.isConsentHeld)
    }

    @Test func aPromptRequestedJustAfterRecordingStartedWaitsForIdleAndShowsOnce() {
        // The updater was started while quiet; dictation began before Sparkle
        // asked on its next main-queue cycle. Quiet is judged at the request.
        let rig = Rig()
        rig.setQuiet(true)
        rig.setQuiet(false)
        var shown = 0
        rig.deferral.presentConsent { shown += 1 }
        #expect(shown == 0, "the prompt must not take focus mid-dictation")
        #expect(rig.deferral.isConsentHeld)
        rig.resume()
        #expect(shown == 0, "still busy")
        rig.setQuiet(true)
        rig.resume()
        rig.resume()
        #expect(shown == 1)
        #expect(!rig.deferral.isConsentHeld)
    }

    @Test func aHeldPromptComesBeforeAHeldInstallAndCheck() {
        let rig = Rig()
        var shown = 0
        var installs = 0
        rig.deferral.presentConsent { shown += 1 }
        _ = rig.deferral.postponeRelaunch { installs += 1 }
        _ = rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true)
        rig.setQuiet(true)
        rig.resume()
        #expect((shown, installs, rig.checks) == (1, 0, 0))
        rig.resume()
        #expect((shown, installs, rig.checks) == (1, 1, 0))
        rig.resume()
        #expect((shown, installs, rig.checks) == (1, 1, 1))
    }

    @Test func askingToCheckForUpdatesShowsAHeldPromptImmediately() {
        let rig = Rig()
        var shown = 0
        #expect(!rig.deferral.presentHeldConsentNow(), "nothing held yet")
        rig.deferral.presentConsent { shown += 1 }
        #expect(rig.deferral.presentHeldConsentNow())
        #expect(shown == 1)
        rig.setQuiet(true)
        rig.resume()
        #expect(shown == 1, "released once")
    }

    @Test func aPromptAnsweredFromSettingsIsNotShownLater() {
        let rig = Rig()
        var shown = 0
        rig.deferral.presentConsent { shown += 1 }
        rig.deferral.dropHeldConsent()
        rig.setQuiet(true)
        rig.resume()
        #expect(shown == 0)
    }

    // MARK: - Scheduled checks

    @Test func aTimerDrivenCheckIsRefusedOnceAutomaticChecksAreOff() {
        let rig = Rig()
        rig.setQuiet(true)
        #expect(rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true))
        #expect(
            !rig.deferral.allowsScheduledCheck(automaticChecksEnabled: false),
            "Sparkle's timer fired after the user withdrew consent, even while quiet"
        )
        rig.setQuiet(false)
        #expect(!rig.deferral.allowsScheduledCheck(automaticChecksEnabled: false))
        rig.setQuiet(true)
        rig.resume()
        #expect(rig.checks == 0, "a refusal for lack of consent is not remembered as a deferred check")
    }

    @Test func aDeferredCheckIsDroppedWhenAutomaticChecksWereTurnedOffMeanwhile() {
        let rig = Rig()
        #expect(!rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true), "a scheduled check came due while busy")
        rig.automaticChecks = false
        rig.setQuiet(true)
        rig.resume()
        #expect(rig.checks == 0, "the user withdrew consent; no request may go out")
        rig.automaticChecks = true
        rig.resume()
        #expect(rig.checks == 0, "and it is not replayed later either")
    }

    @Test func aScheduledCheckWaitsWhileBusyAndRunsOnceWhenQuiet() {
        let rig = Rig()
        #expect(!rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true))
        #expect(!rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true), "a second refusal does not queue a second check")
        rig.resume()
        #expect(rig.checks == 0, "still busy")
        rig.setQuiet(true)
        rig.resume()
        rig.resume()
        #expect(rig.checks == 1)
    }

    @Test func aScheduledCheckRunsImmediatelyWhenQuiet() {
        let rig = Rig()
        rig.setQuiet(true)
        #expect(rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true))
        rig.resume()
        #expect(rig.checks == 0, "nothing was held back")
    }

    @Test func theRelaunchToInstallWaitsWhileBusyAndResumesOnce() {
        let rig = Rig()
        var installs = 0
        #expect(rig.deferral.postponeRelaunch { installs += 1 })
        rig.resume()
        #expect(installs == 0)
        rig.setQuiet(true)
        rig.resume()
        rig.resume()
        #expect(installs == 1, "the saved handler is released once")
    }

    @Test func theRelaunchIsNotPostponedWhenQuiet() {
        let rig = Rig()
        rig.setQuiet(true)
        #expect(!rig.deferral.postponeRelaunch { Issue.record("must not be saved") })
        rig.resume()
    }

    @Test func committingToTheInstallReservesTheAppAndAFailureReleasesIt() {
        let rig = Rig()
        #expect(rig.deferral.postponeRelaunch {})
        #expect(rig.reservations == 0, "still waiting; nothing is reserved yet")
        rig.setQuiet(true)
        rig.resume()
        #expect(rig.reservations == 1)
        rig.deferral.installAbandoned()
        rig.deferral.installAbandoned()
        #expect(rig.releases == 1, "released once, and only after a commitment")
    }

    @Test func aPostponedInstallIsForgottenWhenTheInstallerFailsBeforeItRuns() {
        let rig = Rig()
        var installs = 0
        #expect(rig.deferral.postponeRelaunch { installs += 1 })
        rig.deferral.installAbandoned()
        rig.setQuiet(true)
        rig.resume()
        #expect(installs == 0, "the handler's installer is gone; running it would only block the app")
        #expect(rig.reservations == 0, "and nothing may be reserved for a relaunch that cannot happen")
    }

    @Test func theReservationHoldsUntilSparkleReportsAnOutcome() async throws {
        let rig = Rig()
        rig.setQuiet(true)
        #expect(!rig.deferral.postponeRelaunch {})
        try await Task.sleep(for: .milliseconds(300))
        rig.setQuiet(false)
        rig.resume()
        #expect(rig.releases == 0, "no timer: Sparkle may still be waiting for a modal session to end")
        rig.deferral.installAbandoned()
        #expect(rig.releases == 1, "only Sparkle's abort or a cycle ending without relaunch lets go")
    }

    @Test func anInstallThatProceedsRightAwayAlsoReservesTheApp() {
        let rig = Rig()
        rig.setQuiet(true)
        #expect(!rig.deferral.postponeRelaunch {})
        #expect(rig.reservations == 1)
    }

    @Test func aFailureWithoutACommittedInstallReleasesNothing() {
        let rig = Rig()
        rig.deferral.installAbandoned()
        #expect(rig.releases == 0)
    }

    @Test func aHeldInstallGoesBeforeAHeldCheck() {
        let rig = Rig()
        var installs = 0
        _ = rig.deferral.allowsScheduledCheck(automaticChecksEnabled: true)
        _ = rig.deferral.postponeRelaunch { installs += 1 }
        rig.setQuiet(true)
        rig.resume()
        #expect(installs == 1)
        #expect(rig.checks == 0, "the app is about to relaunch; the check follows on the next idle moment")
        rig.resume()
        #expect(rig.checks == 1)
    }

    @Test func aScheduledAlertOnlyInterruptsWhenQuietAndInImmediateFocus() {
        let rig = Rig()
        #expect(!rig.deferral.allowsInterruptingAlert(immediateFocus: true), "busy")
        rig.setQuiet(true)
        #expect(!rig.deferral.allowsInterruptingAlert(immediateFocus: false), "the user is working elsewhere")
        #expect(rig.deferral.allowsInterruptingAlert(immediateFocus: true))
    }

    @Test func everyExclusivePhaseAndUnfinishedOnboardingCountAsBusy() {
        for phase in AppPhase.allCases {
            let busy = !UpdateQuietness.isQuiet(phase: phase, onboardingComplete: true)
            #expect(busy == (phase != .idle), "\(phase.rawValue)")
        }
        #expect(!UpdateQuietness.isQuiet(phase: .idle, onboardingComplete: false))
        #expect(!UpdateQuietness.isQuiet(phase: .idle, onboardingComplete: true, publishing: true), "Meeting Notes is still saving")
        #expect(UpdateQuietness.isQuiet(phase: .idle, onboardingComplete: true))
    }

    @Test func aDebugBuildStartsTheUpdaterOnlyOnRequest() {
        #expect(!UpdaterLaunchPolicy.startsUpdater(isDebugBuild: true, arguments: ["EchoNode"]))
        #expect(UpdaterLaunchPolicy.startsUpdater(isDebugBuild: true, arguments: ["EchoNode", UpdaterLaunchPolicy.debugArgument]))
        #expect(UpdaterLaunchPolicy.startsUpdater(isDebugBuild: false, arguments: ["EchoNode"]))
    }
}

@MainActor
struct UpdateInstallReservationTests {
    private func makeDeferral(_ state: AppState) -> UpdateDeferral {
        UpdateDeferral(
            isQuiet: { UpdateQuietness.isQuiet(phase: state.phase, onboardingComplete: true) },
            reserveForInstall: { state.transition(to: .installingUpdate) },
            releaseInstallReservation: { state.transition(to: .idle) }
        )
    }

    @Test func nothingNewStartsOnceTheInstallIsCommitted() {
        let state = AppState()
        let deferral = makeDeferral(state)
        state.transition(to: .recording)
        #expect(deferral.postponeRelaunch {})
        state.transition(to: .transcribing)
        state.transition(to: .inserting)
        state.transition(to: .idle)
        deferral.resume(automaticChecksEnabled: { true }, checkInBackground: {})

        #expect(state.phase == .installingUpdate)
        for next in AppPhase.allCases where next != .idle && next != .installingUpdate {
            #expect(!state.transition(to: next), "\(next) must not start while the app is relaunching")
        }
        #expect(state.phase == .installingUpdate)
        if case .captureReserved(.updateInstall)? = CaptureOutcome.refusedStart(during: state.phase) {} else {
            Issue.record("dictation must be refused with the update notice")
        }
        if case .captureReserved(.updateInstall)? = CommandOutcome.refusedStart(during: state.phase) {} else {
            Issue.record("Command Mode must be refused with the update notice")
        }
    }

    @Test func aPostponedRelaunchWaitsForMeetingNotesToFinishPublishing() {
        let state = AppState()
        let deferral = UpdateDeferral(
            isQuiet: { UpdateQuietness.isQuiet(phase: state.phase, onboardingComplete: true, publishing: state.publicationsInFlight > 0) },
            reserveForInstall: { state.transition(to: .installingUpdate) }
        )
        var installs = 0
        var resumes = 0
        state.observePublicationsEnding {
            resumes += 1
            deferral.resume(automaticChecksEnabled: { true }, checkInBackground: {})
        }
        state.beginPublication()
        state.beginPublication()
        #expect(deferral.postponeRelaunch { installs += 1 }, "the run is over (idle) but its result is still being saved")
        state.endPublication()
        #expect((installs, resumes, state.phase) == (0, 0, .idle), "one publication still running")
        state.endPublication()
        #expect((installs, resumes, state.phase) == (1, 1, .installingUpdate))
    }

    @Test func aFailedInstallGivesTheAppBack() {
        let state = AppState()
        let deferral = makeDeferral(state)
        #expect(!deferral.postponeRelaunch {})
        #expect(state.phase == .installingUpdate)
        deferral.installAbandoned()
        #expect(state.phase == .idle)
        #expect(state.transition(to: .recording))
    }

    @Test func theInstallReservationIsOnlyReachableFromIdleAndCarriesItsOwnNotice() {
        for other in AppPhase.allCases where other != .idle && other != .installingUpdate {
            #expect(!other.canTransition(to: .installingUpdate), "\(other)")
            #expect(!AppPhase.installingUpdate.canTransition(to: other), "\(other)")
        }
        #expect(AppPhase.installingUpdate.captureReservation == .updateInstall)
    }
}
