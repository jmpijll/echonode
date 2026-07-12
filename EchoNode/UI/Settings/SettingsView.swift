import SwiftUI

/// Identifies each settings tab so it can be selected programmatically
/// (e.g. the menu bar's "Open History" jumps straight to `.history`).
nonisolated enum SettingsTab: Hashable {
    case general, dictation, models, aiPolish, dictionary, appOverrides, history, about
}

/// Tabbed settings window (SwiftUI `Settings` scene). Each tab's content
/// lives in its own file alongside this one.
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
            Tab("Transcription", systemImage: "waveform", value: SettingsTab.models) {
                ModelsSettingsTab()
            }
            Tab("AI Polish", systemImage: "sparkles", value: SettingsTab.aiPolish) {
                AIPolishSettingsTab()
            }
            Tab("Dictionary", systemImage: "character.book.closed", value: SettingsTab.dictionary) {
                DictionarySettingsTab()
            }
            Tab("Per-App Settings", systemImage: "app.badge", value: SettingsTab.appOverrides) {
                AppOverridesSettingsTab()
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
