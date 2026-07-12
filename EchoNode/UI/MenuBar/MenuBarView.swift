import SwiftUI

/// Content of the menu bar menu — the app's primary surface.
struct MenuBarView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(dependencies.appState.phase.displayName)
            .onAppear {
                // Menu opening is a natural moment to re-check TCC state so the
                // Start Dictation enablement is never stale.
                dependencies.permissions.refresh()
            }

        if case let .downloading(progress) = dependencies.modelManager.status[dependencies.settings.transcriptionEngine] {
            Text("Setting up speech recognition — \(Int(progress * 100))%")
        }

        if let outcome = dependencies.dictation.lastOutcome {
            Text(outcome.statusDescription)
        }
        if let outcome = dependencies.commandMode.lastOutcome {
            Text(outcome.statusDescription)
        }

        Divider()

        Button(dependencies.dictation.isDictating ? "Stop Dictation" : "Start Dictation") {
            dependencies.dictation.toggleDictation()
        }
        .disabled(!canToggleDictation)
        .help(
            dependencies.permissions.microphone.isGranted
                ? "Or hold the Fn (Globe) key and speak."
                : "Grant microphone access first via Setup & Permissions."
        )

        Button(dependencies.commandMode.isRunning ? "Stop Command Mode" : "Start Command Mode") {
            dependencies.commandMode.toggleCommand()
        }
        .disabled(!canToggleCommandMode)
        .help("Select text, then speak an instruction — or speak with nothing selected to generate inline.")

        Button("Open History") {
            NSApp.activate()
            dependencies.selectedSettingsTab = .history
            openSettings()
        }

        Button(dependencies.scratchpad.isVisible ? "Hide Scratchpad" : "Show Scratchpad") {
            dependencies.scratchpad.toggle()
        }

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

    /// Toggling is possible while idle (with microphone access) or while
    /// dictation itself is recording — not while Command Mode is running,
    /// and not during the brief processing phases, which ignore clicks
    /// rather than queueing them.
    private var canToggleDictation: Bool {
        if dependencies.dictation.isDictating {
            return true
        }
        return dependencies.appState.phase == .idle && dependencies.permissions.microphone.isGranted
    }

    private var canToggleCommandMode: Bool {
        if dependencies.commandMode.isRunning {
            return true
        }
        return dependencies.appState.phase == .idle && dependencies.permissions.microphone.isGranted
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
