import AppKit
import SwiftUI

/// Owns the floating recording pill's window.
///
/// The panel is a borderless, non-activating `NSPanel` so it can never steal
/// focus from the app being dictated into — that would redirect the inserted
/// text. It ignores mouse events, joins every Space (including full-screen
/// apps), and floats at status-bar level near the bottom of the active screen.
@MainActor final class HUDPanelController {
    private let appState: AppState
    private let audio: AudioCaptureService
    private var panel: NSPanel?

    init(appState: AppState, audio: AudioCaptureService) {
        self.appState = appState
        self.audio = audio
    }

    func show() {
        let panel = panel ?? makePanel()
        position(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: RecordingHUDMetrics.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the pill draws its own material edge
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentViewController = NSHostingController(
            rootView: RecordingHUDView(appState: appState, audio: audio)
        )
        self.panel = panel
        return panel
    }

    /// Bottom-center of the screen the user is working on, above the Dock.
    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - RecordingHUDMetrics.size.width / 2,
            y: visible.minY + 24
        )
        panel.setFrame(NSRect(origin: origin, size: RecordingHUDMetrics.size), display: false)
    }
}
