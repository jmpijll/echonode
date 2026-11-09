// Isolated AppKit/AX probe. Only reads/writes its own off-screen window.
// No clipboard, key events, microphone, app data or TCC requests.
import AppKit
import ApplicationServices
import Foundation

private final class Delay: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: Double = 0
    func set(_ value: Double) {
        lock.lock()
        seconds = value
        lock.unlock()
    }

    func get() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return seconds
    }
}

private let delay = Delay()

@MainActor private final class SlowTextView: NSTextView {
    override nonisolated func accessibilityRole() -> NSAccessibility.Role? {
        let seconds = delay.get()
        if seconds > 0 {
            Thread.sleep(forTimeInterval: seconds)
        }
        return .textArea
    }
}

@main struct AXReplay {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let field = SlowTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        field.string = ""
        window.contentView = field
        window.orderFront(nil)
        app.finishLaunching()
        let pid = ProcessInfo.processInfo.processIdentifier
        Thread { @Sendable in
            let root = AXUIElementCreateApplication(pid)
            guard let target = findText(root, depth: 0) else {
                emit("own_ax_unavailable=true")
                DispatchQueue.main.async { NSApp.terminate(nil) }
                return
            }
            let text = String(repeating: "a", count: 600)
            report("native_600_character_write") {
                AXUIElementSetAttributeValue(target, kAXSelectedTextAttribute as CFString, text as CFString)
            }
            let value = read(target, kAXValueAttribute)
            emit("native_written_characters=\((value as? String)?.count ?? -1)")
            delay.set(8)
            report("default_timeout_delayed_role") {
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(target, kAXRoleAttribute as CFString, &value)
            }
            // Let the old server handler finish before starting an independent
            // request. This is an isolated target delay, never an app deadline.
            Thread.sleep(forTimeInterval: 9)
            _ = AXUIElementSetMessagingTimeout(target, 0.1)
            report("bounded_timeout_delayed_role") {
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(target, kAXRoleAttribute as CFString, &value)
            }
            _ = AXUIElementSetMessagingTimeout(target, 0)
            delay.set(0)
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }.start()
        app.run()
        withExtendedLifetime(window) {}
    }

    private nonisolated static func read(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private nonisolated static func findText(_ element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth < 8 else { return nil }
        if read(element, kAXRoleAttribute) as? String == kAXTextAreaRole {
            return element
        }
        let attributes = depth == 0 ? [kAXWindowsAttribute, kAXChildrenAttribute] : [kAXChildrenAttribute]
        for attribute in attributes {
            for child in read(element, attribute) as? [AXUIElement] ?? [] {
                if let result = findText(child, depth: depth + 1) {
                    return result
                }
            }
        }
        return nil
    }

    private nonisolated static func report(_ name: String, operation: () -> AXError) {
        let start = ContinuousClock.now
        let error = operation()
        let elapsed = start.duration(to: .now).components
        emit("\(name)_seconds=\(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18) ax_error=\(error.rawValue)")
    }

    private nonisolated static func emit(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
    }
}
