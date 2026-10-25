import AppKit

/// Only here for `applicationShouldHandleReopen`, which SwiftUI's `App`
/// lifecycle has no equivalent of.
final class EchoNodeAppDelegate: NSObject, NSApplicationDelegate {
    /// Launching EchoNode again (Finder, Spotlight, `open`) while it runs
    /// reaches this. A menu-bar app with a hidden or crowded-out icon would
    /// otherwise give the user no way in, so with nothing else on screen
    /// the second launch opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        // The action SwiftUI's `Settings` scene registers; the `openSettings`
        // environment action is only reachable from inside a view.
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        WindowActivation.activateNewestWindow()
        return true
    }
}
