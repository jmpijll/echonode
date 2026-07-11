import SwiftUI

/// Content of the menu bar menu — the app's primary surface.
struct MenuBarView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Status: \(dependencies.appState.phase.displayName)")
            .onAppear {
                // Menu opening is a natural moment to re-check TCC state so the
                // Start Dictation enablement is never stale.
                dependencies.permissions.refresh()
            }

        if let outcome = dependencies.dictation.lastOutcome {
            Text(outcome.statusDescription)
        }

        Divider()

        Button(dependencies.appState.phase == .recording ? "Stop Dictation" : "Start Dictation") {
            dependencies.dictation.toggleDictation()
        }
        .disabled(!canToggleDictation)
        .help(
            dependencies.permissions.microphone.isGranted
                ? "Or hold the Fn (Globe) key and speak."
                : "Grant microphone access first via Setup & Permissions."
        )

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

    /// Toggling is possible while idle (with microphone access) or recording;
    /// the brief processing phases ignore clicks rather than queueing them.
    private var canToggleDictation: Bool {
        switch dependencies.appState.phase {
        case .idle: dependencies.permissions.microphone.isGranted
        case .recording: true
        case .transcribing, .inserting: false
        }
    }

    /// Standard about panel; the app is LSUIElement so it must activate itself first.
    private func showAboutPanel() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: AppInfo.privacyStatement,
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
            )
        ])
    }
}
