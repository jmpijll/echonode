import SwiftUI

/// Content of the menu bar menu — the app's primary surface.
struct MenuBarView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Status: \(dependencies.appState.phase.displayName)")

        Divider()

        Button("Start Dictation") {
            // Wired up in M2 (hotkeys + audio capture).
        }
        .disabled(true)
        .help("Coming soon — audio capture arrives in milestone M2.")

        Button("Open History") {
            // Wired up in M4 (dictation history).
        }
        .disabled(true)
        .help("Coming soon — dictation history arrives in milestone M4.")

        Divider()

        Button("Settings…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")

        Button("Setup & Permissions…") {
            NSApp.activate()
            openWindow(id: WindowID.onboarding)
        }

        Divider()

        Button("About EchoNode") {
            showAboutPanel()
        }

        Button("Quit EchoNode") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    /// Standard about panel; the app is LSUIElement so it must activate itself first.
    private func showAboutPanel() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: AppInfo.privacyStatement,
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
            ),
        ])
    }
}
