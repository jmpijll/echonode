import AppKit

extension Notification.Name {
    /// Posted when the app is launched again while already running and has
    /// nothing on screen. `MenuBarIcon` (always alive, and inside a scene
    /// where SwiftUI's `openSettings` action works) turns it into Settings.
    static let echoNodeReopenRequested = Notification.Name("EchoNodeReopenRequested")
}

/// Only here for `applicationShouldHandleReopen`, which SwiftUI's `App`
/// lifecycle has no equivalent of.
final class EchoNodeAppDelegate: NSObject, NSApplicationDelegate {
    /// Launching EchoNode again (Finder, Spotlight, `open`) while it runs
    /// reaches this. A menu-bar app with a hidden or crowded-out icon would
    /// otherwise give the user no way in, so with nothing else on screen
    /// the second launch asks for Settings. The delegate can't open it
    /// itself: only SwiftUI's `openSettings` environment action reliably
    /// creates the Settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
        return true
    }
}
