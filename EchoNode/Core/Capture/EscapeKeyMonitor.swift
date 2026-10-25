import CoreGraphics

/// Reports Esc presses while it is running; faked in tests.
@MainActor protocol EscapeKeyMonitoring: AnyObject {
    var onEscape: (() -> Void)? { get set }
    /// Returns `false` when the key cannot be observed (missing Accessibility trust).
    @discardableResult func start() -> Bool
    func stop()
}

/// Watches for Esc system-wide via a listen-only `CGEventTap`, the same
/// mechanism as `FnKeyMonitor`. The HUD panel is deliberately never key, so
/// no responder-chain approach can see the key.
///
/// Unlike the always-on Fn and mouse-button taps, this one exists only while
/// a recording is running (`RecordingCancelGate` starts and stops it), so no
/// keystroke is observed the rest of the time. Listen-only: the Esc still
/// reaches the frontmost app, and a plain Esc is the only key ever inspected.
@MainActor final class EscapeKeyMonitor: EscapeKeyMonitoring {
    var onEscape: (() -> Void)?

    private static let escapeKeyCode: Int64 = 53

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let monitor = Unmanaged<EscapeKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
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
            Log.audio.error("Escape key event tap creation failed — Accessibility trust is missing")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        runLoopSource = source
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
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                Log.audio.warning("Escape key event tap was disabled by the system — re-enabled")
            }
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventKeycode) == Self.escapeKeyCode,
                  event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                  event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate])
            else { return }
            onEscape?()
        default:
            break
        }
    }
}
