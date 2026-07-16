import SwiftUI

/// Identifies each settings tab so it can be selected programmatically
/// (e.g. the menu bar's "Open History" jumps straight to `.history`).
nonisolated enum SettingsTab: Hashable {
    case general, dictation, models, aiPolish, dictionary, appOverrides, history, about

    /// The Settings window's height while this tab is showing (M13) —
    /// see `SettingsView.body`'s comment for how these were derived.
    var settingsWindowHeight: CGFloat {
        switch self {
        case .general: 480 // 320 clipped M15's new Microphone section; re-measured live and bumped.
        case .dictation: 720
        case .models: 380
        case .aiPolish: 650
        case .dictionary: 480
        case .appOverrides: 550
        case .history: 480
        case .about: 320
        }
    }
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
        // Height is fixed per tab, not auto-sized (M13; previously one
        // fixed 680pt height for all 8) — the Settings window does not
        // resize itself when switching tabs, it keeps whatever size it had
        // when first shown, so a single shared height either clips a tall
        // tab or leaves a short one mostly empty. Each value below was
        // measured live against the tab's real rendered content (screenshot
        // + pixel measurement, not guessed), with headroom added for a
        // realistic amount of added dynamic content (a few more dictionary
        // entries, app categories, or per-app overrides). History and About
        // are deliberately not measured against their content: History's
        // list already scrolls internally by design regardless of entry
        // count, and About's content is short and centered, not naturally
        // tall — giving either a large fixed height would just relocate
        // dead space rather than removing it.
        .frame(width: 720, height: dependencies.selectedSettingsTab.settingsWindowHeight)
        .animation(.easeInOut(duration: 0.18), value: dependencies.selectedSettingsTab)
        .scenePadding()
    }
}
