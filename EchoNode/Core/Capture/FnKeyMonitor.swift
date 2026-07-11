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

    private(set) var isMonitoring = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnIsDown = false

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
            isMonitoring = false
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
        isMonitoring = true
        Log.audio.info("Fn event tap started")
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
        fnIsDown = false
        isMonitoring = false
        Log.audio.info("Fn event tap stopped")
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system disables taps that stall; re-enable to keep dictation alive.
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                Log.audio.warning("Fn event tap was disabled by the system — re-enabled")
            }
        case .flagsChanged:
            let isDown = event.flags.contains(.maskSecondaryFn)
            guard isDown != fnIsDown else { return }
            fnIsDown = isDown
            onEdge?(isDown ? .down : .up)
        default:
            break
        }
    }
}
