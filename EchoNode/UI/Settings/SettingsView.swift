import SwiftUI

/// Tabbed settings window (SwiftUI `Settings` scene).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsTab()
            }
            Tab("Dictation", systemImage: "mic") {
                PlaceholderSettingsTab(
                    symbol: "mic",
                    title: "Dictation",
                    message: "Hotkey choice, hold-to-talk vs. toggle, and sound feedback arrive with audio capture (M2)."
                )
            }
            Tab("Models", systemImage: "cpu") {
                PlaceholderSettingsTab(
                    symbol: "cpu",
                    title: "Models",
                    message: "Transcription engine selection, model downloads, and language options arrive with transcription (M3)."
                )
            }
            Tab("Dictionary", systemImage: "character.book.closed") {
                PlaceholderSettingsTab(
                    symbol: "character.book.closed",
                    title: "Dictionary",
                    message: "Personal dictionary and voice snippets arrive with the cleanup pipeline (M5)."
                )
            }
            Tab("History", systemImage: "clock.arrow.circlepath") {
                PlaceholderSettingsTab(
                    symbol: "clock.arrow.circlepath",
                    title: "History",
                    message: "Searchable dictation history arrives with text insertion (M4)."
                )
            }
            Tab("About", systemImage: "info.circle") {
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
