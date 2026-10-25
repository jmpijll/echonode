import SwiftUI

/// Identifies each settings tab so it can be selected programmatically
/// (e.g. the menu bar's "Open History" jumps straight to `.history`).
nonisolated enum SettingsTab: Hashable, CaseIterable {
    case general, dictation, models, aiPolish, dictionary, transforms, vocabulary, appOverrides, history, insights, about, experimental

    /// Raw literal shared by both `title` (wrapped for display) and the
    /// sidebar search index (resolved via `String(localized:)`) — a single
    /// source so the two can never drift apart. Same literal each tab used
    /// pre-M35, so the existing `en`/`nl` catalog entries carry over
    /// unchanged.
    var rawTitle: String {
        switch self {
        case .general: "General"
        case .dictation: "Dictation"
        case .models: "Speech Engine"
        case .aiPolish: "AI Polish"
        case .dictionary: "Dictionary"
        case .transforms: "Transforms"
        case .vocabulary: "Vocabulary"
        case .appOverrides: "Per-App Settings"
        case .history: "History"
        case .insights: "Insights"
        case .about: "About"
        case .experimental: "Experimental"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(rawTitle)
    }

    /// Same SF Symbol each tab used as its toolbar icon pre-M35.
    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .dictation: "mic"
        case .models: "waveform"
        case .aiPolish: "sparkles"
        case .dictionary: "character.book.closed"
        case .transforms: "wand.and.stars"
        case .vocabulary: "textformat.abc"
        case .appOverrides: "app.badge"
        case .history: "clock.arrow.circlepath"
        case .insights: "chart.bar.xaxis"
        case .about: "info.circle"
        case .experimental: "flask"
        }
    }

    /// Colored icon-tile tint (M35) — purely cosmetic, matching System
    /// Settings' own per-row colored squares; doesn't map to anything
    /// else in the app, so any distinct-enough color per row is fine.
    var tint: Color {
        switch self {
        case .general: .gray
        case .dictation: .red
        case .models: .blue
        case .aiPolish: .purple
        case .dictionary: .orange
        case .transforms: .indigo
        case .vocabulary: .teal
        case .appOverrides: .cyan
        case .history: .brown
        case .insights: .green
        case .about: .gray
        case .experimental: .mint
        }
    }
}

/// One sidebar row's icon: a colored rounded-square tile behind the SF
/// Symbol (M35) — matches System Settings' own row style. `Tab`'s built-in
/// label doesn't support per-row tinting like this, which is why the
/// sidebar is a plain `List` of these rather than `TabView`'s
/// `.sidebarAdaptable` style (that style was spiked first; its sidebar
/// column width isn't customizable — `.navigationSplitViewColumnWidth` has
/// no effect on it — so longer Dutch labels like "Per-app-instellingen"
/// truncated with no fix available. A hand-built `NavigationSplitView`
/// gives real control over that width instead).
private struct SettingsSidebarIcon: View {
    let tab: SettingsTab

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tab.tint.gradient)
            .frame(width: 24, height: 24)
            .overlay {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

/// One control worth surfacing in sidebar search (M35) — `label` is the
/// exact literal string that control already uses in its own tab file, so
/// it resolves through the same catalog entry rather than a separate,
/// possibly-drifting copy. Deliberately each control's own name/section
/// title, not full description paragraphs — matches System Settings' own
/// search, which indexes control names, not body copy.
private struct SearchableSetting {
    let tab: SettingsTab
    let label: String
}

/// Settings window (SwiftUI `Settings` scene): a native, non-collapsible
/// sidebar with inline search (M35), replacing the classic top icon
/// toolbar every tab used through M34. Each tab's content lives in its own
/// file alongside this one, unchanged by this redesign — only how the 12
/// tabs are navigated between (and now searched) changed.
struct SettingsView: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var searchQuery = ""

    /// A single static window size (M35) — replacing one fixed height per
    /// tab, which resized (and visibly could stutter) on every tab switch.
    /// `.dictation`/`.models`/`.aiPolish` (the three tallest tabs' real
    /// content) scroll past this height inside their own `Form`, which
    /// already scrolls by default — nothing extra was needed to support
    /// that. Chosen so the other 9 of 12 tabs need no scrolling at all;
    /// re-verify live if a future tab's content changes that balance.
    private static let windowSize = CGSize(width: 800, height: 640)

    private static let searchIndex: [SearchableSetting] = [
        SearchableSetting(tab: .general, label: "Launch EchoNode at login"),
        SearchableSetting(tab: .general, label: "Play a sound when recording starts and stops"),
        SearchableSetting(tab: .general, label: "Mute system audio while dictating"),
        SearchableSetting(tab: .general, label: "Input device"),
        SearchableSetting(tab: .general, label: "Prefer built-in microphone"),
        SearchableSetting(tab: .dictation, label: "Use the Fn (Globe) key"),
        SearchableSetting(tab: .dictation, label: "Use a spare mouse button"),
        SearchableSetting(tab: .dictation, label: "Custom shortcut"),
        SearchableSetting(tab: .dictation, label: "Hotkey behavior"),
        SearchableSetting(tab: .dictation, label: "Language"),
        SearchableSetting(tab: .dictation, label: "Recognize whispered speech"),
        SearchableSetting(tab: .dictation, label: "Command Mode shortcut"),
        SearchableSetting(tab: .dictation, label: "Show/hide shortcut"),
        SearchableSetting(tab: .models, label: "Show live-text Speech Engines first"),
        SearchableSetting(tab: .models, label: "Show experimental Speech Engines"),
        SearchableSetting(tab: .aiPolish, label: "Cleanup intensity"),
        SearchableSetting(tab: .aiPolish, label: "Standing Instruction"),
        SearchableSetting(tab: .aiPolish, label: "Tone by App Category"),
        SearchableSetting(tab: .aiPolish, label: "App Categories"),
        SearchableSetting(tab: .dictionary, label: "Personal Dictionary"),
        SearchableSetting(tab: .dictionary, label: "Voice Snippets"),
        SearchableSetting(tab: .transforms, label: "Saved Transforms"),
        SearchableSetting(tab: .vocabulary, label: "Enable vocabulary boosting"),
        SearchableSetting(tab: .vocabulary, label: "Saved Terms"),
        SearchableSetting(tab: .appOverrides, label: "Disable dictation for this app"),
        SearchableSetting(tab: .appOverrides, label: "Speech Engine"),
        SearchableSetting(tab: .appOverrides, label: "Site Rules"),
        SearchableSetting(tab: .history, label: "Search dictations"),
        SearchableSetting(tab: .history, label: "Clear All"),
        SearchableSetting(tab: .insights, label: "Words dictated"),
        SearchableSetting(tab: .insights, label: "Dictation time"),
        SearchableSetting(tab: .insights, label: "Time saved vs. typing"),
        SearchableSetting(tab: .insights, label: "By App"),
        SearchableSetting(tab: .insights, label: "Filler words"),
        SearchableSetting(tab: .insights, label: "Self-corrections"),
        SearchableSetting(tab: .insights, label: "Pace"),
        SearchableSetting(tab: .insights, label: "Words you correct most"),
        SearchableSetting(tab: .about, label: "GitHub"),
        SearchableSetting(tab: .about, label: "Report an Issue"),
        SearchableSetting(tab: .experimental, label: "Highlight uncertain words in History"),
        SearchableSetting(tab: .experimental, label: "Flag uncertain words after inserting"),
        SearchableSetting(tab: .experimental, label: "Review uncertain dictations before inserting"),
        SearchableSetting(tab: .experimental, label: "Only transcribe my voice"),
        SearchableSetting(tab: .experimental, label: "Enroll Voice"),
        SearchableSetting(tab: .experimental, label: "Translate dictation to another language"),
        SearchableSetting(tab: .experimental, label: "Translate into")
    ]

    /// `List(selection:)` needs an optional binding; the underlying
    /// `selectedSettingsTab` stays non-optional (menu bar shortcuts like
    /// "Open History" assign it directly) — a `nil` write from the list
    /// (no row selected) is simply ignored, keeping whatever was selected.
    private var selection: Binding<SettingsTab?> {
        Binding(
            get: { dependencies.selectedSettingsTab },
            set: { newValue in
                if let newValue {
                    dependencies.selectedSettingsTab = newValue
                }
            }
        )
    }

    /// Resolves to the current locale's actual on-screen text, so typing a
    /// Dutch word matches a Dutch label — not the raw English source key.
    private func localized(_ raw: String) -> String {
        String(localized: String.LocalizationValue(raw))
    }

    /// Tabs (canonical order) whose own title or at least one indexed
    /// setting label matches `query`, paired with which of their labels
    /// specifically matched (rendered as sub-rows). Empty when `query` is
    /// empty — the call site treats that as "show the plain, unfiltered
    /// list" rather than "nothing matches."
    private func searchResults(for query: String) -> [(tab: SettingsTab, matchedLabels: [String])] {
        guard !query.isEmpty else { return [] }
        return SettingsTab.allCases.compactMap { tab in
            let titleMatches = localized(tab.rawTitle).localizedCaseInsensitiveContains(query)
            let matchedLabels = Self.searchIndex
                .filter { $0.tab == tab }
                .map { localized($0.label) }
                .filter { $0.localizedCaseInsensitiveContains(query) }
            return (titleMatches || !matchedLabels.isEmpty) ? (tab, matchedLabels) : nil
        }
    }

    var body: some View {
        @Bindable var dependencies = dependencies
        let results = searchResults(for: searchQuery)

        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: selection) {
                if searchQuery.isEmpty {
                    ForEach(SettingsTab.allCases, id: \.self) { tab in
                        sidebarRow(tab).tag(tab)
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                } else {
                    ForEach(results, id: \.tab) { result in
                        sidebarRow(result.tab, matchedLabels: result.matchedLabels).tag(result.tab)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 260)
            .searchable(text: $searchQuery, placement: .sidebar, prompt: Text("Search Settings"))
            // Locked open, per the owner's direct feedback — a collapsible
            // sidebar adds a visible toggle control to the toolbar and
            // grows the header for no benefit in a window this size. The
            // `columnVisibility` binding above is a permanently-`.all`
            // constant; this additionally removes the toggle button
            // itself so there's no dead control left sitting in the
            // toolbar either.
            .toolbar(removing: .sidebarToggle)
        } detail: {
            tabContent(for: dependencies.selectedSettingsTab)
                .scenePadding()
        }
        // A single static size, per the owner's direct feedback — a
        // per-tab height animated the whole window's frame on every
        // switch, which could visibly stutter. See `windowSize`'s comment
        // for which tabs scroll internally as a result.
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
    }

    private func sidebarRow(_ tab: SettingsTab, matchedLabels: [String] = []) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(tab.title)
            } icon: {
                SettingsSidebarIcon(tab: tab)
            }
            ForEach(matchedLabels, id: \.self) { label in
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 32)
            }
        }
    }

    /// A flat 12-way dispatch to each tab's own content view — one trivial
    /// case per line, not genuinely complex logic — trips SwiftLint's
    /// cyclomatic_complexity ceiling (10) purely on case count.
    @ViewBuilder
    // swiftlint:disable:next cyclomatic_complexity
    private func tabContent(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettingsTab()
        case .dictation: DictationSettingsTab()
        case .models: ModelsSettingsTab()
        case .aiPolish: AIPolishSettingsTab()
        case .dictionary: DictionarySettingsTab()
        case .transforms: TransformsSettingsTab()
        case .vocabulary: VocabularySettingsTab()
        case .appOverrides: AppOverridesSettingsTab()
        case .history: HistorySettingsTab()
        case .insights: InsightsSettingsTab()
        case .about: AboutSettingsTab()
        case .experimental: ExperimentalSettingsTab()
        }
    }
}
