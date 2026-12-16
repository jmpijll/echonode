import Foundation

/// One control worth surfacing in sidebar search — `label` is the
/// exact literal string that control already uses in its own tab file, so
/// it resolves through the same catalog entry rather than a separate,
/// possibly-drifting copy. Deliberately each control's own name/section
/// title, not full description paragraphs — matches System Settings' own
/// search, which indexes control names, not body copy.
nonisolated struct SearchableSetting: Hashable {
    let tab: SettingsTab
    let label: String
    var appBundleID: String?
}

/// Static sidebar search index and pure query matching for `SettingsView`.
nonisolated enum SettingsSearchIndex {
    static let entries: [SearchableSetting] = [
        SearchableSetting(tab: .general, label: "Launch EchoNode at login"),
        SearchableSetting(tab: .general, label: "Play a sound when recording starts and stops"),
        SearchableSetting(tab: .general, label: "Mute system audio while dictating"),
        SearchableSetting(tab: .general, label: "Microphone"),
        SearchableSetting(tab: .general, label: "Add microphone"),
        SearchableSetting(tab: .general, label: "Show other devices"),
        SearchableSetting(tab: .general, label: "About"),
        SearchableSetting(tab: .general, label: "Automatically check for updates"),
        SearchableSetting(tab: .general, label: "Acknowledgements"),
        SearchableSetting(tab: .general, label: "GitHub"),
        SearchableSetting(tab: .general, label: "Report an Issue"),
        SearchableSetting(tab: .dictation, label: "Dictation shortcut"),
        SearchableSetting(tab: .dictation, label: "Add another shortcut…"),
        SearchableSetting(tab: .dictation, label: "Use the Fn (Globe) key"),
        SearchableSetting(tab: .dictation, label: "Use a spare mouse button"),
        SearchableSetting(tab: .dictation, label: "Button"),
        SearchableSetting(tab: .dictation, label: "Custom shortcut"),
        SearchableSetting(tab: .dictation, label: "Hotkey behavior"),
        SearchableSetting(tab: .dictation, label: "Language"),
        SearchableSetting(tab: .dictation, label: "Suggest switching language"),
        SearchableSetting(tab: .dictation, label: "Languages you speak"),
        SearchableSetting(tab: .dictation, label: "Recognize whispered speech"),
        SearchableSetting(tab: .dictation, label: "Uncertain words"),
        SearchableSetting(tab: .dictation, label: "Translate dictation to another language"),
        SearchableSetting(tab: .dictation, label: "Translate into"),
        SearchableSetting(tab: .dictation, label: "Check my voice before inserting"),
        SearchableSetting(tab: .dictation, label: "Enroll Voice"),
        SearchableSetting(tab: .dictation, label: "Re-enroll"),
        SearchableSetting(tab: .dictation, label: "Speech Engine"),
        SearchableSetting(tab: .dictation, label: "Show experimental Speech Engines"),
        SearchableSetting(tab: .cleanup, label: "Cleanup & Polish"),
        SearchableSetting(tab: .cleanup, label: "Cleanup intensity"),
        SearchableSetting(tab: .cleanup, label: "Undo cleanup shortcut"),
        SearchableSetting(tab: .cleanup, label: "Standing Instruction"),
        SearchableSetting(tab: .cleanup, label: "Command Mode"),
        SearchableSetting(tab: .cleanup, label: "Command Mode shortcut"),
        SearchableSetting(tab: .cleanup, label: "Scratchpad"),
        SearchableSetting(tab: .cleanup, label: "Show/hide shortcut"),
        SearchableSetting(tab: .cleanup, label: "Transforms"),
        SearchableSetting(tab: .cleanup, label: "Saved Transforms"),
        SearchableSetting(tab: .words, label: "Vocabulary"),
        SearchableSetting(tab: .words, label: "Enable vocabulary boosting"),
        SearchableSetting(tab: .words, label: "Learn words from my corrections"),
        SearchableSetting(tab: .words, label: "Remove all learned words"),
        SearchableSetting(tab: .words, label: "Saved Terms"),
        SearchableSetting(tab: .words, label: "Personal Dictionary"),
        SearchableSetting(tab: .words, label: "Voice Snippets"),
        SearchableSetting(tab: .apps, label: "Tone by App Category"),
        SearchableSetting(tab: .apps, label: "Keep my words"),
        SearchableSetting(tab: .apps, label: "Add App…"),
        SearchableSetting(tab: .apps, label: "Category"),
        SearchableSetting(tab: .apps, label: "Disable dictation for this app"),
        SearchableSetting(tab: .apps, label: "Cleanup intensity"),
        SearchableSetting(tab: .apps, label: "Speech Engine"),
        SearchableSetting(tab: .apps, label: "Language"),
        SearchableSetting(tab: .apps, label: "Remove app"),
        SearchableSetting(tab: .apps, label: "Site Rules"),
        SearchableSetting(tab: .apps, label: "Dictation for this site"),
        SearchableSetting(tab: .apps, label: "Detect Current URL"),
        SearchableSetting(tab: .library, label: "Search dictations"),
        SearchableSetting(tab: .library, label: "Clear All"),
        SearchableSetting(tab: .library, label: "Words dictated"),
        SearchableSetting(tab: .library, label: "Dictation time"),
        SearchableSetting(tab: .library, label: "Time saved vs. typing"),
        SearchableSetting(tab: .library, label: "By App"),
        SearchableSetting(tab: .library, label: "Coach"),
        SearchableSetting(tab: .library, label: "Filler words"),
        SearchableSetting(tab: .library, label: "Self-corrections"),
        SearchableSetting(tab: .library, label: "Pace"),
        SearchableSetting(tab: .library, label: "Words you correct most"),
        SearchableSetting(tab: .library, label: "Keep recordings for 7 days")
    ]

    /// Tabs (canonical order) whose own title or at least one indexed
    /// setting label matches `query`, paired with which of their labels
    /// specifically matched (rendered as sub-rows). Empty when `query` is
    /// empty — the call site treats that as "show the plain, unfiltered
    /// list" rather than "nothing matches."
    static func results(
        for query: String,
        appBundleIDs: [String],
        displayName: (String) -> String = InstalledApplicationDirectory.cachedDisplayName(forBundleID:),
        localize: (String) -> String = localized
    ) -> [(tab: SettingsTab, matchedLabels: [SearchableSetting])] {
        guard !query.isEmpty else { return [] }
        return SettingsTab.allCases.compactMap { tab in
            let titleMatches = localize(tab.rawTitle).localizedCaseInsensitiveContains(query)
            var matchedLabels = entries
                .filter { $0.tab == tab }
                .filter { localize($0.label).localizedCaseInsensitiveContains(query) }
            if tab == .apps {
                let apps = AppsListModel.entries(bundleIDs: appBundleIDs, name: displayName)
                matchedLabels += apps.filter { $0.name.localizedCaseInsensitiveContains(query) }.map {
                    SearchableSetting(tab: .apps, label: $0.name, appBundleID: $0.bundleID)
                }
            }
            return (titleMatches || !matchedLabels.isEmpty) ? (tab, matchedLabels) : nil
        }
    }

    /// Resolves to the current locale's actual on-screen text, so typing a
    /// Dutch word matches a Dutch label — not the raw English source key.
    static func localized(_ raw: String) -> String {
        String(localized: String.LocalizationValue(raw))
    }
}
