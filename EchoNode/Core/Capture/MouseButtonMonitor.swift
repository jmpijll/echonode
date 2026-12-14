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
            applyButtonState(isDown: false)
        }
    }

    /// Reads whether the watched button is physically held right now, or `nil`
    /// when the system cannot report it. Replaceable so tests can drive the
    /// re-enable reconciliation without a real mouse event.
    var currentButtonIsDown: (Int) -> Bool? = { button in
        // `CGEventSource` names only left/right/center; the extra buttons this
        // monitor offers have no readable live state, so a held press is
        // treated as released on re-enable instead.
        guard (0 ... 2).contains(button), let mouseButton = CGMouseButton(rawValue: UInt32(button)) else { return nil }
        return CGEventSource.buttonState(.combinedSessionState, button: mouseButton)
    }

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
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        runLoopSource = nil
        edges.reset()
        Log.audio.info("Mouse button event tap stopped")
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

    /// Re-syncs with live button state after the system re-enabled the tap,
    /// reporting the edge that was missed while it was disabled.
    func reconcileEdgeState() {
        if let edge = edges.reconcile(liveIsDown: currentButtonIsDown(buttonNumber)) {
            onEdge?(edge)
        }
    }
}
