import SwiftUI

/// Identifies each settings tab so it can be selected programmatically
/// (e.g. the menu bar's "Open History" jumps straight to `.history`).
nonisolated enum SettingsTab: Hashable {
    case general, dictation, models, aiPolish, dictionary, transforms, vocabulary, appOverrides, history, insights, about, experimental

    /// The Settings window's height while this tab is showing (M13) —
    /// see `SettingsView.body`'s comment for how these were derived.
    var settingsWindowHeight: CGFloat {
        switch self {
        case .general: 480 // 320 clipped M15's new Microphone section; re-measured live and bumped.
        case .dictation: 720
        case .models: 380
        case .aiPolish: 820 // M29 added a "Standing Instruction" section; re-measure if content grows further.
        case .dictionary: 480
        case .transforms: 480 // M16 — same shape as Dictionary; re-measure if content grows meaningfully.
        case .vocabulary: 550 // M22 — Dictionary's shape plus a toggle + download-status row.
        case .appOverrides: 550
        case .history: 480
        case .insights: 480 // M18 — same shape as History; re-measure if content grows meaningfully.
        case .about: 320
        case .experimental: 320 // M34 — one toggle + explanatory text; re-measure as more features land here.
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
            Tab("Transforms", systemImage: "wand.and.stars", value: SettingsTab.transforms) {
                TransformsSettingsTab()
            }
            // Grouped from here on: SwiftUI's ViewBuilder caps a single
            // result-builder block at 10 direct children (buildBlock's
            // overloads only go up to 10 arguments) — M22 added an 11th
            // tab, tripping it. `Group` combines its contents into one
            // child from the enclosing builder's point of view; it has no
            // effect on `TabView`'s rendering (each `Tab` inside is still
            // its own toolbar icon).
            Group {
                Tab("Vocabulary", systemImage: "textformat.abc", value: SettingsTab.vocabulary) {
                    VocabularySettingsTab()
                }
                Tab("Per-App Settings", systemImage: "app.badge", value: SettingsTab.appOverrides) {
                    AppOverridesSettingsTab()
                }
                Tab("History", systemImage: "clock.arrow.circlepath", value: SettingsTab.history) {
                    HistorySettingsTab()
                }
                Tab("Insights", systemImage: "chart.bar.xaxis", value: SettingsTab.insights) {
                    InsightsSettingsTab()
                }
                Tab("About", systemImage: "info.circle", value: SettingsTab.about) {
                    AboutSettingsTab()
                }
                Tab("Experimental", systemImage: "flask", value: SettingsTab.experimental) {
                    ExperimentalSettingsTab()
                }
            }
        }
        // Tabs stay in the classic top icon toolbar (not the sidebar style —
        // tried once, reverted: it looked wrong for a small settings window).
        // The original 480pt width only fit ~5 tabs before macOS tucked the
        // rest behind a "more toolbar items" overflow chevron; widened to
        // 720pt until all 8 rendered directly with no overflow (M13). M16
        // added a 9th tab (Transforms) at the same 720pt, M18 added a
        // 10th (Insights) and widened to 800pt, M22 added an 11th
        // (Vocabulary) and widened to 880pt, and M34 added a 12th
        // (Experimental), which needed a further widen to 960pt — 880pt
        // was live-verified to still tuck the 12th tab behind the overflow
        // chevron. Re-verify live each time a tab is added; widen further
        // if a future one doesn't fit.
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
        .frame(width: 960, height: dependencies.selectedSettingsTab.settingsWindowHeight)
        .animation(.easeInOut(duration: 0.18), value: dependencies.selectedSettingsTab)
        .scenePadding()
    }
}
