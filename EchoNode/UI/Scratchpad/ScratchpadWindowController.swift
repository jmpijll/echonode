import AppKit
import KeyboardShortcuts
import SwiftUI

/// Owns the floating scratchpad window.
///
/// Unlike `HUDPanelController`'s panel, this one must be able to become key
/// — the user types directly into it, and Accessibility needs its text view
/// to be the focused element so dictation can insert into it via the exact
/// same path (`kAXSelectedTextAttribute`) it uses for any other app; no
/// dedicated capture loop is needed for the scratchpad itself.
@MainActor @Observable final class ScratchpadWindowController: NSObject, NSWindowDelegate {
    private let settings: SettingsStore
    private var panel: NSPanel?

    /// Drives the menu bar's "Show/Hide Scratchpad" label — kept in sync
    /// with the close button too via `windowWillClose`, not just `toggle()`.
    private(set) var isVisible = false

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// Call once at app start: wires the global toggle hotkey (Option+S by default).
    func activate() {
        KeyboardShortcuts.onKeyDown(for: .scratchpad) { [weak self] in self?.toggle() }
    }

    func toggle() {
        let panel = panel ?? makePanel()
        if panel.isVisible {
            panel.orderOut(nil)
            isVisible = false
        } else {
            // Verified live: `makeKeyAndOrderFront` alone is enough for the
            // panel to actually receive keystrokes (and so for AX to route
            // dictation into it) even though this accessory app never shows
            // up as "frontmost" in the traditional sense — LSUIElement apps
            // have no Dock icon/app menu to switch to, so key-window status,
            // not app activation, is what matters here. `activate` is kept
            // only to raise the panel visually above whatever was in front.
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            panel.makeKeyAndOrderFront(nil)
            isVisible = true
        }
    }

    func windowWillClose(_ notification: Notification) {
        isVisible = false
    }

    private func makePanel() -> NSPanel {
        let panel = ScratchpadPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 320),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        panel.title = String(localized: "Scratchpad")
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        // The close button orders the panel out, not deallocates it — this
        // instance is reused across toggles, matching `HUDPanelController`.
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = NSHostingController(rootView: ScratchpadView(settings: settings))
        panel.center()
        panel.setFrameAutosaveName("Scratchpad")
        panel.delegate = self
        self.panel = panel
        return panel
    }
}

/// The scratchpad's window — a type of its own so insertion can tell "the user
/// is typing into the scratchpad" from "into some other EchoNode window".
final class ScratchpadPanel: NSPanel {}
