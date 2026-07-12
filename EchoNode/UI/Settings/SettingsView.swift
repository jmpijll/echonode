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
        // Tabs stay in the classic top icon toolbar (not the sidebar style —
        // tried once, reverted: it looked wrong for a small settings window).
        // The previous 480pt width only fit ~5 of these 8 tabs before macOS
        // tucked the rest behind a "more toolbar items" overflow chevron;
        // widened until all 8 render directly with no overflow.
        //
        // Height is fixed (not auto-sized) because the Settings window does
        // not resize itself when switching tabs — it keeps whatever size it
        // had when first shown, so a short first tab (General) silently
        // clipped taller tabs' bottom content with no visible scrollbar.
        // AI Polish is the tallest tab; 680 was sized against its content
        // with zero app-category assignments (each added row needs more).
        .frame(width: 720, height: 680)
        .scenePadding()
    }
}
