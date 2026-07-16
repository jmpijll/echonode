import CoreGraphics

/// Watches a single, configurable "extra" mouse button system-wide via a
/// listen-only `CGEventTap` (M15) — the mouse-button counterpart to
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
    var buttonNumber: Int = 3

    private(set) var isMonitoring = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var buttonIsDown = false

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
            isMonitoring = false
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
        isMonitoring = true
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
        buttonIsDown = false
        isMonitoring = false
        Log.audio.info("Mouse button event tap stopped")
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system disables taps that stall; re-enable to keep dictation alive.
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                Log.audio.warning("Mouse button event tap was disabled by the system — re-enabled")
            }
        case .otherMouseDown, .otherMouseUp:
            guard event.getIntegerValueField(.mouseEventButtonNumber) == buttonNumber else { return }
            let isDown = type == .otherMouseDown
            guard isDown != buttonIsDown else { return }
            buttonIsDown = isDown
            onEdge?(isDown ? .down : .up)
        default:
            break
        }
    }
}
