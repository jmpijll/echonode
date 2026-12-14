import CoreGraphics

/// Watches the Fn (Globe) key system-wide via a listen-only `CGEventTap`.
///
/// The tap observes `flagsChanged` events and reports edges when the
/// `.maskSecondaryFn` bit flips. Creating the tap requires Accessibility
/// trust (which also covers Input Monitoring for listen-only taps); when
/// that is missing `start()` fails and the app degrades to the
/// KeyboardShortcuts-based hotkey instead of crashing or prompting.
@MainActor final class FnKeyMonitor {
    /// Called on the main actor for every Fn press (`.down`) and release (`.up`).
    var onEdge: ((HotkeyEdge) -> Void)?

    /// Reads whether Fn is physically held right now. Replaceable so tests can
    /// drive the re-enable reconciliation without a real keyboard event.
    var currentFnIsDown: () -> Bool = {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
    }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var edges = EventTapEdgeState()

    /// Creates and enables the event tap. Returns `false` when macOS refuses
    /// the tap (missing Accessibility trust) so callers can surface that state.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let monitor = Unmanaged<FnKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                // The tap's run-loop source lives on the main run loop, so the
                // callback always arrives on the main actor.
                MainActor.assumeIsolated {
                    monitor.handle(type: type, event: event)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.audio.error("Fn event tap creation failed — Accessibility trust is missing")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
        Log.audio.info("Fn event tap started")
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            }
            CFMachPortInvalidate(tap)
            self.tap = nil
            runLoopSource = nil
            Log.audio.info("Fn event tap stopped")
        }
        // A press that was in progress is over as far as this monitor is
        // concerned; report its release so hold-to-talk isn't stranded.
        endHeldPress()
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system disables taps that stall; re-enable to keep dictation alive.
            guard let tap else { return }
            CGEvent.tapEnable(tap: tap, enable: true)
            // A release that happened while the tap was off never reached us:
            // re-sync so a held press can't stay inverted.
            reconcileEdgeState()
            Log.audio.warning("Fn event tap was disabled by the system — re-enabled")
        case .flagsChanged:
            applyFnState(isDown: event.flags.contains(.maskSecondaryFn))
        default:
            break
        }
    }

    /// Applies one Fn reading, reporting an edge only when it flips the state.
    /// The tap callback's body, split out so tests can drive it directly.
    func applyFnState(isDown: Bool) {
        if let edge = edges.observe(isDown: isDown) {
            onEdge?(edge)
        }
    }

    /// Re-syncs with live Fn state after the system re-enabled the tap. This is
    /// release-only: a missed release ends the held press, and a press that
    /// began while the tap was off is ignored until it is released.
    func reconcileEdgeState() {
        if let edge = edges.reconcileAfterReenable(isCurrentlyDown: currentFnIsDown()) {
            onEdge?(edge)
        }
    }

    /// Forgets a held press, reporting its release when one was tracked.
    private func endHeldPress() {
        let wasDown = edges.isDown
        edges.reset()
        if wasDown {
            onEdge?(.up)
        }
    }
}
