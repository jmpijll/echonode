import AppKit

/// Makes a just-opened SwiftUI window (Settings, onboarding) or AppKit panel
/// (the standard About panel) genuinely receive keyboard input.
///
/// `LSUIElement` sets this app's activation policy to `.accessory` at launch
/// (no Dock icon, no app-switcher entry) — correct for a menu-bar-only app,
/// but accessory-policy apps are also, in practice, unreliable at becoming
/// the *key* window even after `NSApp.activate()`/`NSRunningApplication
/// .current.activate(...)` and `makeKeyAndOrderFront`: their window can be
/// frontmost by z-order and even by `lsappinfo front`'s notion of "the
/// active app," while still failing to take real keyboard focus — verified
/// live via screenshots showing the window's traffic-light buttons in their
/// dimmed/inactive style, and via a failed type-into-field round trip, both
/// while every "am I frontmost" signal available to the app itself said yes.
/// `ScratchpadWindowController` sidesteps this because an `NSPanel` *can*
/// become key under `.accessory` policy; a normal `NSWindow` (what SwiftUI's
/// `Settings`/`Window` scenes create) cannot, reliably.
///
/// The fix used here — briefly promoting to `.regular` policy while any of
/// these windows is open, reverting to `.accessory` once none remain — is a
/// known, deliberate trade-off (a Dock icon flashes in while Settings/
/// onboarding is open) used by other menu-bar utilities for exactly this
/// class of bug. It was chosen over guessing at more `activate()` call
/// variants because `.accessory` windows' key-window eligibility is a
/// documented AppKit limitation, not a timing race this app's code could
/// paper over.
@MainActor
enum WindowActivation {
    private static var closeObserver: NSObjectProtocol?

    /// Call right after `openSettings()`, `openWindow(id:)`, or
    /// `NSApp.orderFrontStandardAboutPanel(...)`.
    static func activateNewestWindow() {
        NSApp.setActivationPolicy(.regular)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        observeForPolicyRevert()
        pollForKeyableWindow(attemptsLeft: 20)
    }

    /// `openSettings()`/`openWindow(id:)` don't create their `NSWindow`
    /// synchronously, so a single dispatch tick can run before it exists.
    private static func pollForKeyableWindow(attemptsLeft: Int) {
        guard attemptsLeft > 0 else { return }
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            pollForKeyableWindow(attemptsLeft: attemptsLeft - 1)
        }
    }

    /// Reverts to `.accessory` (removing the Dock icon again) once every
    /// non-panel window has closed — the HUD and scratchpad are `NSPanel`s
    /// and stay excluded, since they never trigger the promotion themselves.
    ///
    /// Doesn't inspect which window is closing (that would mean carrying the
    /// notification's non-`Sendable` `NSWindow` across a closure boundary,
    /// which Swift 6 strict concurrency rejects even for same-thread,
    /// synchronous hops) — `willCloseNotification` fires just before the
    /// window is actually removed, so a short delay lets `NSApp.windows`
    /// settle before re-checking what's left.
    private static func observeForPolicyRevert() {
        guard closeObserver == nil else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    let anyOthersOpen = NSApp.windows.contains { $0.isVisible && !($0 is NSPanel) }
                    if !anyOthersOpen {
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
            }
        }
    }
}
