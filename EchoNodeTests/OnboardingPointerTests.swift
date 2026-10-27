import AppKit
@testable import EchoNode
import Testing

@MainActor struct OnboardingPointerTests {
    @Test func unavailableOrInvisibleAnchorsAreRejected() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visible = CGRect(x: 100, y: 770, width: 24, height: 24)
        #expect(OnboardingPointer.anchorIsVisible(windowVisible: true, frame: visible, screens: [screen]))
        #expect(!OnboardingPointer.anchorIsVisible(windowVisible: false, frame: visible, screens: [screen]))
        #expect(!OnboardingPointer.anchorIsVisible(windowVisible: true, frame: .zero, screens: [screen]))
        #expect(!OnboardingPointer.anchorIsVisible(windowVisible: true, frame: visible, screens: []))
        #expect(!OnboardingPointer.anchorIsVisible(windowVisible: true, frame: visible.offsetBy(dx: 2000, dy: 0), screens: [screen]))
    }

    @Test func fallbackIsUsedAndMarkedOnlyWhenItAppears() {
        var pending = true
        var popovers = 0
        var huds = 0
        func attempt(popoverShown: Bool, hudShown: Bool) {
            OnboardingPointerPresentation.presentIfPending(isPending: pending, showPopover: {
                popovers += 1
                return popoverShown
            }, showHUD: {
                huds += 1
                return hudShown
            }, markShown: { pending = false })
        }
        attempt(popoverShown: false, hudShown: false)
        #expect(pending)
        attempt(popoverShown: false, hudShown: true)
        #expect(!pending)
        attempt(popoverShown: true, hudShown: true)
        #expect(popovers == 2)
        #expect(huds == 2)
    }

    @Test func visiblePopoverNeedsNoFallback() {
        var fallbackCalled = false
        var marked = false
        OnboardingPointerPresentation.presentIfPending(isPending: true, showPopover: { true }, showHUD: {
            fallbackCalled = true
            return true
        }, markShown: { marked = true })
        #expect(marked)
        #expect(!fallbackCalled)
    }

    @Test func pendingRequestSurvivesReloadUntilPresentationSucceeds() throws {
        let suite = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        #expect(!settings.onboardingPointerPending)
        settings.onboardingPointerPending = true
        let reloaded = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        OnboardingPointerPresentation.presentIfPending(
            isPending: reloaded.onboardingPointerPending,
            showPopover: { false }, showHUD: { false }, markShown: { reloaded.onboardingPointerPending = false }
        )
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }).onboardingPointerPending)
        OnboardingPointerPresentation.presentIfPending(
            isPending: reloaded.onboardingPointerPending,
            showPopover: { false }, showHUD: { true }, markShown: { reloaded.onboardingPointerPending = false }
        )
        #expect(!SettingsStore(defaults: defaults, hasCustomShortcut: { false }).onboardingPointerPending)
    }

    @Test func menuTrackingClosesPopoverOnceAndTimeoutDoesNotCloseAgain() {
        let center = NotificationCenter()
        var timeout: (() -> Void)?
        var closes = 0
        var cancellations = 0
        let dismissal = OnboardingPointerDismissal(center: center, schedule: { action in
            timeout = action
            return { cancellations += 1 }
        }, close: { closes += 1 })
        center.post(name: NSMenu.didBeginTrackingNotification, object: nil)
        timeout?()
        #expect(closes == 1)
        #expect(cancellations == 1)
        withExtendedLifetime(dismissal) {}
    }

    @Test func timeoutClosesPopoverWhenNoMenuOpens() {
        let center = NotificationCenter()
        var timeout: (() -> Void)?
        var closes = 0
        var cancellations = 0
        let dismissal = OnboardingPointerDismissal(center: center, schedule: { action in
            timeout = action
            return { cancellations += 1 }
        }, close: { closes += 1 })
        timeout?()
        center.post(name: NSMenu.didBeginTrackingNotification, object: nil)
        #expect(closes == 1)
        #expect(cancellations == 1)
        withExtendedLifetime(dismissal) {}
    }

    @Test func transientDismissalCleansUpObserverTimerAndOwner() {
        let center = NotificationCenter()
        var timeout: (() -> Void)?
        var closes = 0
        var cancellations = 0
        var cleaned = 0
        let dismissal = OnboardingPointerDismissal(center: center, schedule: { action in
            timeout = action
            return { cancellations += 1 }
        }, close: { closes += 1 }, onClosed: { cleaned += 1 })
        dismissal.popoverDidClose(Notification(name: Notification.Name("test")))
        center.post(name: NSMenu.didBeginTrackingNotification, object: nil)
        timeout?()
        #expect(closes == 0)
        #expect(cancellations == 1)
        #expect(cleaned == 1)
    }

    @Test func pendingPointerWaitsUntilTheAppReturnsToIdle() {
        let state = AppState()
        var pending = true
        var presentations = 0
        let retry = OnboardingPointerRetry(appState: state, isPending: { pending }, present: {
            presentations += 1
            pending = false
        })
        #expect(state.transition(to: .recording))
        retry.attempt()
        retry.attempt()
        #expect(pending)
        #expect(presentations == 0)
        #expect(state.transition(to: .idle))
        #expect(!pending)
        #expect(presentations == 1)
        #expect(state.transition(to: .recording))
        #expect(state.transition(to: .idle))
        #expect(presentations == 1)
    }
}
