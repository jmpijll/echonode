import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Content of the menu bar menu — the app's primary surface.
struct MenuBarView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    /// M16 — needs `.modelContainer(...)` attached to the `MenuBarExtra`
    /// scene (`EchoNodeApp.swift`); every other SwiftData-backed query in
    /// this codebase lived only in the Settings scene before this.
    @Query(sort: \TransformPreset.sortOrder) private var transforms: [TransformPreset]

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

        // Hidden once stale (M11) — this is a long-running menu-bar app, so
        // a status from a much earlier session shouldn't read as current.
        if dependencies.dictation.lastOutcomeIsRecent, let outcome = dependencies.dictation.lastOutcome {
            Text(outcome.statusDescription)
        }
        if dependencies.commandMode.lastOutcomeIsRecent, let outcome = dependencies.commandMode.lastOutcome {
            Text(outcome.statusDescription)
        }
        if dependencies.fileTranscription.lastOutcomeIsRecent, let outcome = dependencies.fileTranscription.lastOutcome {
            Text(outcome.statusDescription)
        }

        Divider()

        dictationButton
            .disabled(!canToggleDictation)

        commandModeButton
            .disabled(!canToggleCommandMode)
            .help("Select text, then speak an instruction — or speak with nothing selected to generate inline.")

        Divider()

        engineMenu

        languageMenu

        cleanupIntensityMenu

        quickToggles

        Divider()

        transformsMenu

        casingMenu

        Button("Transcribe Audio File…") {
            presentAudioFilePicker()
        }
        .disabled(dependencies.appState.phase != .idle)

        Button("Open History") {
            dependencies.selectedSettingsTab = .history
            openSettings()
            WindowActivation.activateNewestWindow()
        }

        scratchpadButton

        Divider()

        Button("Settings…") {
            openSettings()
            WindowActivation.activateNewestWindow()
        }
        .keyboardShortcut(",")

        Button("Setup & Permissions…") {
            openWindow(id: WindowID.onboarding)
            WindowActivation.activateNewestWindow()
        }

        Divider()

        if AppInfo.offersUpdateCheck {
            Button("Check for Updates…") {
                NSWorkspace.shared.open(AppInfo.releasesURL)
            }
        }

        Button("About EchoNode") {
            showAboutPanel()
        }

        Button("Quit EchoNode") {
            // A recording in progress must never leave system audio muted
            // after the app exits (M11) — discard any in-flight capture
            // rather than run the full pipeline, since we're quitting.
            dependencies.dictation.abortIfActive()
            dependencies.commandMode.abortIfActive()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder
    private var dictationButton: some View {
        if dependencies.dictation.isDictating {
            Button("Stop Dictation") { dependencies.dictation.toggleDictation() }
                .help("Or hold the Fn (Globe) key and speak.")
        } else if dependencies.permissions.microphone.isGranted {
            Button("Start Dictation") { dependencies.dictation.toggleDictation() }
                .help("Or hold the Fn (Globe) key and speak.")
        } else {
            Button("Start Dictation") { dependencies.dictation.toggleDictation() }
                .help("Grant microphone access first via Setup & Permissions.")
        }
    }

    @ViewBuilder
    private var commandModeButton: some View {
        if dependencies.commandMode.isRunning {
            Button("Stop Command Mode") { dependencies.commandMode.toggleCommand() }
        } else {
            Button("Start Command Mode") { dependencies.commandMode.toggleCommand() }
        }
    }

    /// Two flat toggles, grouped with `engineMenu`/`languageMenu`/
    /// `cleanupIntensityMenu` above by the `Divider()`s in `body` rather
    /// than a wrapping submenu — the owner's own correction: the whole menu
    /// is already "quick settings" (Settings itself is where everything
    /// lives), and nesting a submenu inside a submenu to reach a single
    /// toggle is one hover too many. Every entry here stays exactly one
    /// level deep, same as `transformsMenu`/`casingMenu` below.
    @ViewBuilder
    private var quickToggles: some View {
        @Bindable var settings = dependencies.settings
        // Same exact strings as Settings → Dictation/General (not just
        // similar ones) so this reuses those String Catalog entries instead
        // of creating near-duplicate ones.
        Toggle("Recognize whispered speech", isOn: $settings.whisperModeEnabled)
        Toggle("Mute system audio while dictating", isOn: $settings.muteSystemAudioWhileDictating)
    }

    /// Reuses `TranscriptionEngineKind.displayName` exactly as Settings →
    /// Transcription does, so the two stay in sync automatically — same
    /// pattern as `languageMenu` below.
    private var engineMenu: some View {
        Menu("Speech Engine") {
            // Same grouping/ordering as Settings → Speech Engine
            // (`groupedSelectableEngines`) — a `Section` per group gives a
            // native divider + header in the dropdown.
            ForEach(dependencies.settings.groupedSelectableEngines, id: \.isLive) { group in
                Section(group.isLive ? String(localized: "Live text") : String(localized: "Best quality")) {
                    ForEach(group.engines, id: \.self) { kind in
                        Button {
                            dependencies.settings.transcriptionEngine = kind
                        } label: {
                            if dependencies.settings.transcriptionEngine == kind {
                                Label(kind.displayName, systemImage: "checkmark")
                            } else {
                                Text(kind.displayName)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Quick language switch (post-1.0 roadmap) — mirrors the Dictation
    /// settings tab's picker so a multilingual user doesn't have to open
    /// Settings just to switch languages between dictations. Reuses
    /// `DictationLanguage.selectable`/`.displayName` exactly as the
    /// Settings picker does, so the two stay in sync automatically.
    private var languageMenu: some View {
        Menu("Language") {
            ForEach(DictationLanguage.selectable) { language in
                Button {
                    dependencies.settings.dictationLanguage = language
                } label: {
                    if dependencies.settings.dictationLanguage == language {
                        Label(language.displayName, systemImage: "checkmark")
                    } else {
                        Text(language.displayName)
                    }
                }
            }
        }
    }

    /// Same reasoning as `engineMenu`/`languageMenu` — mirrors Settings →
    /// Dictation's own `CleanupIntensity` picker.
    private var cleanupIntensityMenu: some View {
        Menu("Cleanup Intensity") {
            ForEach(CleanupIntensity.allCases, id: \.self) { intensity in
                Button {
                    dependencies.settings.cleanupIntensity = intensity
                } label: {
                    if dependencies.settings.cleanupIntensity == intensity {
                        Label(intensity.displayName, systemImage: "checkmark")
                    } else {
                        Text(intensity.displayName)
                    }
                }
            }
        }
    }

    /// Saved custom rewrite prompts (M16) — apply one to the current
    /// selection without speaking an instruction. Always shown (even with
    /// no presets yet) so "Manage Transforms…" stays discoverable; disabled
    /// the same way `dictationButton`/`commandModeButton` are while
    /// anything else is already running.
    private var transformsMenu: some View {
        Menu("Transforms") {
            if transforms.isEmpty {
                Text("No transforms saved yet.")
            } else {
                ForEach(transforms) { preset in
                    Button(preset.name) {
                        Task { await dependencies.commandMode.runTransform(preset) }
                    }
                    .disabled(!canToggleCommandMode)
                }
                Divider()
            }
            Button("Manage Transforms…") {
                dependencies.selectedSettingsTab = .transforms
                openSettings()
                WindowActivation.activateNewestWindow()
            }
        }
    }

    /// Deterministic casing conversion (M24) applied to the current
    /// selection — no AI model needed, unlike `transformsMenu` above, so
    /// gating on `canToggleCommandMode` here is purely "is anything else
    /// running," not an availability check (`CommandModeCoordinator.runCasing`
    /// has none). Mirrors `transformsMenu`'s always-shown shape.
    private var casingMenu: some View {
        Menu("Casing") {
            ForEach(CasingStyle.allCases) { style in
                Button(style.displayName) {
                    Task { await dependencies.commandMode.runCasing(style) }
                }
                .disabled(!canToggleCommandMode)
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

    /// File transcription (M17, "lite") — a plain file picker, not a drag
    /// target: EchoNode has no Dock icon to drag onto (`LSUIElement`), and a
    /// dedicated drop-target window was scoped out in favor of this simpler
    /// surface, an explicit owner choice among the options offered.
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
