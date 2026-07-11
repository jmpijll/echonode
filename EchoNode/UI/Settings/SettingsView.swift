import KeyboardShortcuts
import SwiftData
import SwiftUI

/// Identifies each settings tab so it can be selected programmatically
/// (e.g. the menu bar's "Open History" jumps straight to `.history`).
nonisolated enum SettingsTab: Hashable {
    case general, dictation, models, dictionary, history, about
}

/// Tabbed settings window (SwiftUI `Settings` scene).
struct SettingsView: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var dependencies = dependencies

        TabView(selection: $dependencies.selectedSettingsTab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) {
                GeneralSettingsTab()
            }
            Tab("Dictation", systemImage: "mic", value: SettingsTab.dictation) {
                DictationSettingsTab()
            }
            Tab("Models", systemImage: "cpu", value: SettingsTab.models) {
                ModelsSettingsTab()
            }
            Tab("Dictionary", systemImage: "character.book.closed", value: SettingsTab.dictionary) {
                PlaceholderSettingsTab(
                    symbol: "character.book.closed",
                    title: "Dictionary",
                    message: "Personal dictionary and voice snippets arrive with the cleanup pipeline (M5)."
                )
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: SettingsTab.history) {
                HistorySettingsTab()
            }
            Tab("About", systemImage: "info.circle", value: SettingsTab.about) {
                AboutSettingsTab()
            }
        }
        .frame(width: 480)
        .scenePadding()
    }
}

/// General preferences that exist today; later milestones extend this tab.
private struct GeneralSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        Form {
            Toggle(
                "Launch EchoNode at login",
                isOn: Binding(
                    get: { dependencies.launchAtLogin.isEnabled },
                    set: { dependencies.launchAtLogin.setEnabled($0) }
                )
            )
            Text("EchoNode lives in the menu bar — starting it at login keeps dictation always one key away.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onAppear { dependencies.launchAtLogin.refresh() }
    }
}

/// Hotkey configuration for the dictation loop.
private struct DictationSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Hotkey behavior", selection: $settings.hotkeyMode) {
                    ForEach(HotkeyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(
                    settings.hotkeyMode == .pushToTalk
                        ? "Recording runs while the key is held down and stops when you release it."
                        : "Press once to start recording, press again to stop."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Use the Fn (Globe) key", isOn: $settings.fnKeyEnabled)
                if settings.fnKeyEnabled, !dependencies.hotkeys.isFnMonitorActive {
                    Label {
                        Text("The Fn key needs Accessibility access. Grant it via Setup & Permissions in the menu bar.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                    }
                    .font(.callout)
                }
                Text(
                    "Tip: set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” "
                        + "so macOS dictation does not open alongside EchoNode."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                KeyboardShortcuts.Recorder("Custom shortcut", name: .dictation)
                Text("An additional shortcut that works even without the Fn key or Accessibility access.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Language", selection: $settings.dictationLanguage) {
                    ForEach(DictationLanguage.selectable) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                Text("Auto-detect works well for most speech; pick a language to speed up recognition or fix misdetection.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Transcription engine selection and model downloads.
private struct ModelsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Engine", selection: $settings.transcriptionEngine) {
                    ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
                Text(
                    "Parakeet v3 covers 25 European languages (incl. Dutch) and is faster; "
                        + "Whisper large-v3-turbo covers 99+ languages."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                    EngineStatusRow(kind: kind)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct EngineStatusRow: View {
    let kind: TranscriptionEngineKind
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        let status = dependencies.modelManager.status[kind] ?? .notDownloaded

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                statusDetail(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            actionButton(status)
        }
    }

    @ViewBuilder
    private func statusDetail(_ status: ModelStatus) -> some View {
        switch status {
        case .notDownloaded:
            Text("Not downloaded")
        case let .downloading(progress):
            ProgressView(value: progress)
                .frame(width: 160)
        case .ready:
            Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func actionButton(_ status: ModelStatus) -> some View {
        switch status {
        case .notDownloaded, .failed:
            Button("Download") {
                Task { await dependencies.modelManager.prepare(kind) }
            }
        case .downloading:
            EmptyView()
        case .ready:
            EmptyView()
        }
    }
}

/// Searchable dictation history: read via SwiftData `@Query` against the
/// shared `ModelContainer` attached to the Settings scene.
private struct HistorySettingsTab: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var entries: [DictationHistoryEntry]
    @State private var searchText = ""

    private var filteredEntries: [DictationHistoryEntry] {
        guard !searchText.isEmpty else { return entries }
        return entries.filter { $0.text.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        VStack(spacing: 8) {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No Dictations Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Text you dictate will show up here.")
                )
                .frame(minHeight: 220)
            } else {
                TextField("Search dictations", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                List {
                    ForEach(filteredEntries) { entry in
                        HistoryRow(entry: entry)
                    }
                    .onDelete(perform: delete)
                }
                .listStyle(.inset)
                .frame(minHeight: 220)

                HStack {
                    Spacer()
                    Button("Clear All", role: .destructive) { clearAll() }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(filteredEntries[index])
        }
        try? modelContext.save()
    }

    private func clearAll() {
        for entry in entries {
            modelContext.delete(entry)
        }
        try? modelContext.save()
    }
}

private struct HistoryRow: View {
    let entry: DictationHistoryEntry

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text)
                    .lineLimit(3)
                Text(entry.timestamp, format: .dateTime)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
    }
}

/// Uniform "coming in milestone X" content for not-yet-built tabs.
private struct PlaceholderSettingsTab: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
        .frame(minHeight: 220)
    }
}

private struct AboutSettingsTab: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.tint)
            Text(AppInfo.name)
                .font(.title2.bold())
            Text("Version \(AppInfo.version)")
                .foregroundStyle(.secondary)

            Text(AppInfo.privacyStatement)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)

            HStack(spacing: 16) {
                Link("GitHub", destination: AppInfo.repositoryURL)
                Link("Report an Issue", destination: AppInfo.issuesURL)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .padding(.vertical, 24)
    }
}
