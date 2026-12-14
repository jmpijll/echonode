import SwiftData
import SwiftUI

/// Everything that varies per app: a list of the apps with their own settings
/// on the left and one detail panel on the right — the app's category (which
/// picks the AI-polish tone), whether dictation is on, and overrides for
/// cleanup intensity, Speech Engine and language. Recognized browsers
/// additionally get site rules that win over the app's own override for a
/// matching URL. A first row opens the tone each category uses.
struct AppsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query private var overrides: [AppOverride]
    @Query(sort: \AppCategoryAssignment.bundleID) private var assignments: [AppCategoryAssignment]

    @State private var requestedSelection: AppsPaneSelection?
    @State private var newBundleID = ""

    private static let listWidth: CGFloat = 220

    var body: some View {
        let entries = listEntries
        let selection = AppsListModel.resolved(requestedSelection, in: entries)

        VStack(alignment: .leading, spacing: 12) {
            Text(
                """
                Customize how EchoNode behaves in specific apps — for example, always transcribe in German \
                for a messaging app, or turn dictation off entirely inside a game.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)

            HStack(spacing: 12) {
                listColumn(entries: entries, selection: selection)
                    .frame(width: Self.listWidth)
                detail(for: selection)
            }
        }
        .onAppear {
            giveCategorizedAppsAnOverride()
            selectRequestedApp()
        }
        .onChange(of: dependencies.microphoneSectionRequest.count) { selectRequestedApp() }
        .onChange(of: overrides.map(\.bundleID)) { _, bundleIDs in
            AppIconCache.shared.prune(keeping: Set(bundleIDs))
        }
    }

    private func selectRequestedApp() {
        let request = dependencies.microphoneSectionRequest
        guard request.isPending, request.target.tab == .apps else { return }
        if let bundleID = request.appBundleID {
            requestedSelection = .app(bundleID)
        } else if ["Tone by App Category", "Keep my words"].contains(request.target.label) {
            requestedSelection = .toneDefaults
        } else if ["Category", "Disable dictation for this app", "Cleanup intensity", "Speech Engine", "Language", "Remove app"]
            .contains(request.target.label) {
            if case .toneDefaults = requestedSelection {
                requestedSelection = listEntries.first.map { .app($0.bundleID) }
            }
        } else if ["Site Rules", "Disable dictation for this site", "Detect Current URL"].contains(request.target.label),
                  let browser = listEntries.first(where: { BrowserURLReader.isKnownBrowser($0.bundleID) }) {
            requestedSelection = .app(browser.bundleID)
        }
    }

    private var listEntries: [AppListEntry] {
        let installed = Dictionary(
            InstalledApplicationDirectory.all().map { ($0.bundleID, $0.displayName) },
            uniquingKeysWith: { first, _ in first }
        )
        return AppsListModel.entries(bundleIDs: overrides.map(\.bundleID)) { installed[$0] ?? $0 }
    }

    private func listColumn(entries: [AppListEntry], selection: AppsPaneSelection?) -> some View {
        VStack(spacing: 8) {
            List(selection: listSelection(current: selection)) {
                Label("Tone by App Category", systemImage: "slider.horizontal.3")
                    .tag(AppsPaneSelection.toneDefaults)
                Section("Apps") {
                    ForEach(entries) { entry in
                        AppListRow(entry: entry)
                            .tag(AppsPaneSelection.app(entry.bundleID))
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel(Text("Apps"))

            AppPickerField(bundleID: $newBundleID, placeholder: String(localized: "Add App…"))
                .settingsAnchor(.apps, "Add App…")
                .onChange(of: newBundleID, addPickedApp)
        }
    }

    private func listSelection(current: AppsPaneSelection?) -> Binding<AppsPaneSelection?> {
        Binding(
            get: { current },
            set: { newValue in
                // Clicking empty space in the list deselects; the detail
                // panel always shows something, so keep what was showing.
                if let newValue {
                    requestedSelection = newValue
                }
            }
        )
    }

    @ViewBuilder
    private func detail(for selection: AppsPaneSelection?) -> some View {
        switch selection {
        case .toneDefaults:
            toneForm
        case let .app(bundleID):
            if let override = overrides.first(where: { $0.bundleID == bundleID }) {
                appForm(for: override)
            }
        case nil:
            ContentUnavailableView {
                Label("No apps yet", systemImage: "app.dashed")
            } description: {
                Text("Add an app to give it its own category, cleanup, Speech Engine or language, or to turn dictation off in it.")
            }
            .settingsAnchor(.apps, dependencies.microphoneSectionRequest.target.label)
        }
    }

    private var toneForm: some View {
        Form {
            Section("Tone by App Category") {
                ForEach(AppCategory.allCases, id: \.self) { category in
                    Picker(category.displayName, selection: toneBinding(for: category)) {
                        ForEach(ToneStyle.allCases, id: \.self) { tone in
                            Text(tone.displayName).tag(tone)
                        }
                    }
                }
                InfoLabel(
                    "Keep my words",
                    Text("Keep my words fixes dictation without rewording. Choose a tone to rephrase; Code defaults to Literal.")
                )
                .settingsAnchor(.apps, "Keep my words")
                Text(
                    """
                    Assign an app to a category in its settings so its tone applies automatically. \
                    Unassigned apps use \u{201C}Other.\u{201D}
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .settingsAnchor(.apps, "Tone by App Category")
        }
        .formStyle(.grouped)
    }

    private func appForm(for override: AppOverride) -> some View {
        Form {
            Section {
                AppDetailHeader(bundleID: override.bundleID)
                    .settingsAnchor(.apps, "App detail")
            }
            Section {
                Picker("Category", selection: categoryBinding(for: override.bundleID)) {
                    ForEach(AppCategory.allCases, id: \.self) { category in
                        Text(category.displayName).tag(category)
                    }
                }
                .settingsAnchor(.apps, "Category")
                AppOverrideRow(override: override, store: dependencies.appOverrides)
                Text(
                    """
                    Switching to a Speech Engine you haven't used before downloads what it needs the first \
                    time you dictate into that app — check the Speech Engine settings beforehand if you'd rather see the progress.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if BrowserURLReader.isKnownBrowser(override.bundleID) {
                Section("Site Rules") {
                    SiteRulesRows(override: override, store: dependencies.appOverrides)
                }
                .settingsAnchor(.apps, "Site Rules")
                .settingsAnchor(.apps, override.urlOverrides.isEmpty ? "Disable dictation for this site" : "Site rule fallback")
            }
            Section {
                Button(role: .destructive) {
                    remove(override)
                } label: {
                    Label("Remove app", systemImage: "trash")
                }
                .settingsAnchor(.apps, "Remove app")
            }
        }
        // A new identity per app, so a site typed or detected for one browser
        // is never still sitting in the add row when another is selected.
        .id(override.bundleID)
        .formStyle(.grouped)
    }

    private func toneBinding(for category: AppCategory) -> Binding<ToneStyle> {
        Binding(
            get: { dependencies.settings.tone(for: category) },
            set: { dependencies.settings.setTone($0, for: category) }
        )
    }

    /// Apps categorized before categories and overrides shared one card have
    /// no override row; an empty one (all "Global default") makes them show up
    /// without changing how they behave. Idempotent.
    private func giveCategorizedAppsAnOverride() {
        let known = Set(overrides.map(\.bundleID))
        for assignment in assignments where !known.contains(assignment.bundleID) {
            dependencies.appOverrides.update(bundleID: assignment.bundleID) { _ in }
        }
    }

    /// "Other" is what an unassigned app resolves to, so choosing it removes
    /// the assignment rather than storing a redundant row.
    private func categoryBinding(for bundleID: String) -> Binding<AppCategory> {
        Binding(
            get: {
                assignments.first { $0.bundleID == bundleID }.flatMap { AppCategory(rawValue: $0.category) } ?? .other
            },
            set: { dependencies.appCategories.set(bundleID: bundleID, category: $0) }
        )
    }

    private func remove(_ override: AppOverride) {
        requestedSelection = AppsListModel.selection(afterRemoving: override.bundleID, from: listEntries)
        dependencies.appCategories.set(bundleID: override.bundleID, category: .other)
        dependencies.appOverrides.delete(override)
    }

    /// The picker hands over the app that was chosen; it becomes a row and
    /// the picker is ready for the next one.
    private func addPickedApp() {
        let bundleID = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else { return }
        dependencies.appOverrides.update(bundleID: bundleID) { _ in }
        requestedSelection = .app(bundleID)
        newBundleID = ""
    }
}

private struct AppListRow: View {
    let entry: AppListEntry

    var body: some View {
        Label {
            Text(entry.name)
        } icon: {
            AppIconView(bundleID: entry.bundleID, size: 20)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AppDetailHeader: View {
    let bundleID: String

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(bundleID: bundleID, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(InstalledApplicationDirectory.displayName(forBundleID: bundleID))
                    .font(.headline)
                Text(bundleID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AppOverrideRow: View {
    let override: AppOverride
    let store: AppOverrideStore
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        Toggle("Disable dictation for this app", isOn: isDisabledBinding)
            .settingsAnchor(.apps, "Disable dictation for this app")
        Picker("Cleanup intensity", selection: cleanupIntensityBinding) {
            Text("Global default").tag(CleanupIntensity?.none)
            ForEach(CleanupIntensity.allCases, id: \.self) { level in
                Text(level.displayName).tag(Optional(level))
            }
        }
        .settingsAnchor(.apps, "Cleanup intensity")
        Picker("Speech Engine", selection: transcriptionEngineBinding) {
            Text("Global default").tag(TranscriptionEngineKind?.none)
            ForEach(selectableEngines, id: \.self) { engine in
                Text(engine.displayName).tag(Optional(engine))
            }
        }
        .settingsAnchor(.apps, "Speech Engine")
        Picker("Language", selection: languageBinding) {
            Text("Global default").tag(DictationLanguage?.none)
            ForEach(DictationLanguage.selectable) { language in
                Text(language.displayName).tag(Optional(language))
            }
        }
        .settingsAnchor(.apps, "Language")
    }

    private var isDisabledBinding: Binding<Bool> {
        Binding(
            get: { override.isDisabled },
            set: { newValue in store.update(bundleID: override.bundleID) { $0.isDisabled = newValue } }
        )
    }

    private var cleanupIntensityBinding: Binding<CleanupIntensity?> {
        Binding(
            get: { override.cleanupIntensity.flatMap(CleanupIntensity.init) },
            set: { newValue in store.update(bundleID: override.bundleID) { $0.cleanupIntensity = newValue?.rawValue } }
        )
    }

    private var selectableEngines: [TranscriptionEngineKind] {
        let current = override.transcriptionEngine.flatMap(TranscriptionEngineKind.init(persisted:))
        return dependencies.settings.selectableEngines(including: current)
    }

    private var transcriptionEngineBinding: Binding<TranscriptionEngineKind?> {
        Binding(
            get: { override.transcriptionEngine.flatMap(TranscriptionEngineKind.init(persisted:)) },
            set: { newValue in store.update(bundleID: override.bundleID) { $0.transcriptionEngine = newValue?.rawValue } }
        )
    }

    private var languageBinding: Binding<DictationLanguage?> {
        Binding(
            get: { override.hasLanguageOverride ? DictationLanguage(isoCode: override.languageISOCode) : nil },
            set: { newValue in
                store.update(bundleID: override.bundleID) {
                    $0.hasLanguageOverride = newValue != nil
                    $0.languageISOCode = newValue?.isoCode
                }
            }
        )
    }
}
