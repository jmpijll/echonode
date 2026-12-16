import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Content of the menu bar menu — the app's primary surface.
struct MenuBarView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    /// Needs `.modelContainer(...)` attached to the `MenuBarExtra`
    /// scene (`EchoNodeApp.swift`); every other SwiftData-backed query in
    /// this codebase lived only in the Settings scene before this.
    @Query(sort: \TransformPreset.sortOrder) private var transforms: [TransformPreset]

    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var history: [DictationHistoryEntry]

    var body: some View {
        Text(dependencies.appState.phase.displayName)
            .onAppear {
                // Menu opening is a natural moment to re-check TCC state so the
                // Start Dictation enablement is never stale.
                dependencies.permissions.refresh()
            }

        if case let .downloading(progress) = dependencies.modelManager.status[dependencies.settings.transcriptionEngine] {
            // Already-localized String, not a literal — takes the
            // StringProtocol initializer (verbatim display), sidestepping
            // any separate LocalizedStringKey interpolation-key question.
            Text(ModelPreparingStatus.message(progress: progress))
        }

        if dependencies.appState.phase == .installingUpdate {
            // The first line already reads "Restarting to update…"; the latest
            // status would be cut off before this advice, so it replaces it.
            Text("If it doesn’t restart, quit and reopen EchoNode.")
        } else if let status = latestStatus {
            if let text = status.copyableDictation(historyText: history.first?.text, isIdle: dependencies.appState.phase == .idle) {
                let preview = StatusMessageFormatting.menuLine(text, maxLength: 42)
                Button(String(localized: "“\(preview)” — Copy")) {
                    FileTranscriptionCoordinator.copyToGeneralPasteboard(text)
                }
                .accessibilityLabel(Text("Copy last dictation: \(preview)"))
                .help(text)
            } else {
                Text(StatusMessageFormatting.menuLine(status.text))
                    .help(status.helpText)
            }
        }

        if !dependencies.dictation.pendingVolatileRecoveries.isEmpty {
            Button("Discard Recovered Recording") {
                dependencies.dictation.discardPendingVolatileRecoveries()
            }
        }

        Divider()

        dictationButton

        Divider()

        languageMenu

        engineMenu

        Button("Transcribe Audio File…") {
            presentAudioFilePicker()
        }
        .disabled(dependencies.appState.phase != .idle)

        Button("Meeting Notes…") {
            dependencies.meetingNotes.show()
        }

        Button("History…") {
            dependencies.selectedSettingsTab = .library
            openSettings()
            WindowActivation.activateNewestWindow()
        }

        Divider()

        Button("Settings…") {
            openSettings()
            WindowActivation.activateNewestWindow()
        }
        .keyboardShortcut(",")

        moreMenu

        Divider()

        Button("Quit EchoNode") {
            // A recording in progress must never leave system audio muted
            // after the app exits — discard any in-flight capture
            // rather than run the full pipeline, since we're quitting.
            dependencies.dictation.abortIfActive()
            dependencies.commandMode.abortIfActive()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    /// The rarely used actions, kept out of the top level so the menu stays
    /// short: Command Mode, Transforms, Casing, the scratchpad, setup, updates
    /// and About.
    private var moreMenu: some View {
        Menu("More") {
            commandModeButton
                .disabled(!canToggleCommandMode)
                .help("Select text, then speak an instruction — or speak with nothing selected to generate inline.")

            transformsMenu

            casingMenu

            scratchpadButton

            Divider()

            Button("Setup & Permissions…") {
                openWindow(id: WindowID.onboarding)
                WindowActivation.activateNewestWindow()
            }

            updatesButton

            Button("About EchoNode") {
                showAboutPanel()
            }
        }
    }

    /// One item for both cases: a scheduled update that was held back so it
    /// would not interrupt is offered here, and the same action brings it up.
    private var updatesButton: some View {
        Button(
            dependencies.updates.hasPendingUpdate ? String(localized: "Update Available…") : String(localized: "Check for Updates…")
        ) {
            dependencies.updates.checkForUpdates()
        }
        .disabled(!dependencies.updates.canCheckForUpdates)
    }

    @ViewBuilder
    private var dictationButton: some View {
        if dependencies.dictation.isDictating {
            Button("Stop Dictation") { dependencies.dictation.toggleDictation() }
                .help("Or hold the Fn (Globe) key and speak.")
        } else if dependencies.permissions.microphone.isGranted {
            Button("Start Dictation") { dependencies.dictation.toggleDictation() }
                .disabled(!canToggleDictation)
                .help("Or hold the Fn (Globe) key and speak.")
        } else {
            Button("Allow Microphone Access…") {
                openWindow(id: WindowID.onboarding)
                WindowActivation.activateNewestWindow()
            }
        }
    }

    private var latestStatus: StatusMessageFormatting.Outcome? {
        var outcomes: [StatusMessageFormatting.Outcome] = []
        if let date = dependencies.dictation.lastOutcomeSetAt, let outcome = dependencies.dictation.lastOutcome {
            let text: String? = switch outcome {
            case let .transcribed(capture), let .recovered(capture): capture.transcript
            default: nil
            }
            outcomes.append(.init(date: date, text: outcome.statusDescription, dictation: text))
        }
        if let date = dependencies.commandMode.lastOutcomeSetAt, let outcome = dependencies.commandMode.lastOutcome {
            outcomes.append(.init(date: date, text: outcome.statusDescription, dictation: nil))
        }
        if let date = dependencies.fileTranscription.lastOutcomeSetAt, let outcome = dependencies.fileTranscription.lastOutcome {
            outcomes.append(.init(date: date, text: outcome.statusDescription, dictation: nil))
        }
        return StatusMessageFormatting.mostRecent(outcomes)
    }

    @ViewBuilder
    private var commandModeButton: some View {
        if dependencies.commandMode.isRunning {
            Button("Stop Command Mode") { dependencies.commandMode.toggleCommand() }
        } else {
            Button("Start Command Mode") { dependencies.commandMode.toggleCommand() }
        }
    }

    /// Reuses `TranscriptionEngineKind.displayName` exactly as Settings →
    /// Dictation does, so the two stay in sync automatically — same
    /// pattern as `languageMenu` above. The current choice is a `Toggle`
    /// (the system's own checkmark) rather than a `Label` with a checkmark
    /// image: macOS 27 hides menu item images.
    private var engineMenu: some View {
        Menu("Speech Engine") {
            // Same grouping/ordering as Settings → Dictation
            // (`groupedSelectableEngines`) — a `Section` per group gives a
            // native divider + header in the dropdown.
            ForEach(dependencies.settings.groupedSelectableEngines, id: \.isLive) { group in
                Section(group.isLive ? String(localized: "Live text") : String(localized: "Best quality")) {
                    ForEach(group.engines, id: \.self) { kind in
                        Toggle(kind.displayName, isOn: Binding(
                            get: { dependencies.settings.transcriptionEngine == kind },
                            set: { _ in dependencies.settings.transcriptionEngine = kind }
                        ))
                    }
                }
            }
        }
    }

    /// Quick language switch (post-1.0 roadmap) — mirrors the Dictation
    /// pane's picker so a multilingual user doesn't have to open
    /// Settings just to switch languages between dictations. Reuses
    /// `DictationLanguage.selectable`/`.displayName` exactly as the
    /// Settings picker does, so the two stay in sync automatically.
    private var languageMenu: some View {
        Menu("Language") {
            ForEach(DictationLanguage.selectable) { language in
                Toggle(language.displayName, isOn: Binding(
                    get: { dependencies.settings.dictationLanguage == language },
                    set: { _ in dependencies.settings.dictationLanguage = language }
                ))
            }
        }
    }

    /// Saved custom rewrite prompts — apply one to the current
    /// selection without speaking an instruction. Always shown (even with
    /// no presets yet) so "Manage Transforms…" stays discoverable; gated
    /// purely on `appState.phase == .idle` since no microphone access is
    /// needed and transforms cannot run during an active recording.
    private var transformsMenu: some View {
        Menu("Transforms") {
            if transforms.isEmpty {
                Text("No transforms saved yet.")
            } else {
                ForEach(transforms) { preset in
                    Button(preset.name) {
                        Task { await dependencies.commandMode.runTransform(preset) }
                    }
                    .disabled(dependencies.appState.phase != .idle)
                }
                Divider()
            }
            Button("Manage Transforms…") {
                dependencies.selectedSettingsTab = .cleanup
                openSettings()
                WindowActivation.activateNewestWindow()
            }
        }
    }

    /// Deterministic casing conversion applied to the current
    /// selection — no microphone or AI model needed, so gated purely on
    /// `appState.phase == .idle`. Mirrors `transformsMenu`'s always-shown shape.
    private var casingMenu: some View {
        Menu("Casing") {
            ForEach(CasingStyle.allCases) { style in
                Button(style.displayName) {
                    Task { await dependencies.commandMode.runCasing(style) }
                }
                .disabled(dependencies.appState.phase != .idle)
            }
        }
        .help("Convert the current selection's casing — camelCase, snake_case, and more.")
    }

    @ViewBuilder
    private var scratchpadButton: some View {
        if dependencies.scratchpad.isVisible {
            Button("Hide Scratchpad") { dependencies.scratchpad.toggle() }
        } else {
            Button("Show Scratchpad") { dependencies.scratchpad.toggle() }
        }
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

    /// File transcription — a plain file picker, not a drag target:
    /// EchoNode has no Dock icon to drag onto (`LSUIElement`).
    private func presentAudioFilePicker() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose an Audio File")
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await dependencies.fileTranscription.transcribeFile(at: url) }
    }

    /// Standard about panel; see `WindowActivation` for why it needs help
    /// becoming key even after `orderFrontStandardAboutPanel`.
    private func showAboutPanel() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: AppInfo.privacyStatement,
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
            )
        ])
        WindowActivation.activateNewestWindow()
    }
}
