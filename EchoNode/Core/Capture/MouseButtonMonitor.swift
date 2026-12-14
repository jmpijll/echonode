import CoreGraphics

/// Watches a single, configurable "extra" mouse button system-wide via a
/// listen-only `CGEventTap` — the mouse-button counterpart to
/// `FnKeyMonitor`, sharing the exact same Accessibility-trust requirement
/// (the same trust already covers both; no separate permission needed).
///
/// Only `.otherMouseDown`/`.otherMouseUp` are observed, never
/// `.leftMouseDown`/`.rightMouseDown` — button numbers 0/1/2 (left/right/
/// middle) stay reserved for their normal system meaning and are never
/// eligible to be bound here, by construction rather than a runtime check.
@MainActor final class MouseButtonMonitor {
    /// Called on the main actor for every matching press (`.down`) and
    /// release (`.up`) of the configured button.
    var onEdge: ((HotkeyEdge) -> Void)?

    /// Which `NSEvent.buttonNumber`-equivalent to watch for — read fresh out
    /// of `CGEvent` on every callback, so a setting change mid-session
    /// (rare, but possible while the tap is already running) takes effect on
    /// the very next click rather than needing a restart.
    var buttonNumber: Int = 3 {
        didSet {
            guard oldValue != buttonNumber else { return }
            // The release belongs to the old button and will never match the
            // new number, so end a held press here rather than leaving the
            // next click read as a release (or ignored).
            endHeldPress()
        }
    }

    /// Reads whether the watched button is physically held right now, or `nil`
    /// when the system cannot report it. Production always returns `nil`:
    /// extra buttons (3–8) are not hardware-verified through
    /// `CGEventSource.buttonState`. On tap re-enable that forces a release when
    /// a press was tracked and leaves an idle tracker idle. Where live state is
    /// known (Fn's flags, for example), a still-held press survives and only a
    /// hold that began during the outage is suppressed. Replaceable so tests
    /// can drive the other reading.
    var liveStateReader: (Int) -> Bool? = { _ in nil }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var edges = EventTapEdgeState()

    /// Creates and enables the event tap. Returns `false` when macOS refuses
    /// the tap (missing Accessibility trust), mirroring `FnKeyMonitor.start()`.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let mask = CGEventMask(1) << CGEventType.otherMouseDown.rawValue
            | CGEventMask(1) << CGEventType.otherMouseUp.rawValue
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let monitor = Unmanaged<MouseButtonMonitor>.fromOpaque(userInfo).takeUnretainedValue()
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
            Log.audio.error("Mouse button event tap creation failed — Accessibility trust is missing")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
        Log.audio.info("Mouse button event tap started (button \(self.buttonNumber, privacy: .public))")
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
            Log.audio.info("Mouse button event tap stopped")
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
            Log.audio.warning("Mouse button event tap was disabled by the system — re-enabled")
        case .otherMouseDown, .otherMouseUp:
            guard event.getIntegerValueField(.mouseEventButtonNumber) == buttonNumber else { return }
            applyButtonState(isDown: type == .otherMouseDown)
        default:
            break
        }
    }

    /// Applies one button reading, reporting an edge only when it flips the
    /// state. The tap callback's body, split out so tests can drive it directly.
    func applyButtonState(isDown: Bool) {
        if let edge = edges.observe(isDown: isDown) {
            onEdge?(edge)
        }
    }

    /// Re-syncs after the system re-enabled the tap. Because the production
    /// reader reports no live state, a tracked press is forced to release and
    /// an idle tracker stays idle, where its eventual unmatched release is
    /// ignored. Press suppression only applies when live state is known to be
    /// down, as `FnKeyMonitor` reads from Fn's flags.
    func reconcileEdgeState() {
        if let edge = edges.reconcileAfterReenable(isCurrentlyDown: liveStateReader(buttonNumber)) {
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
