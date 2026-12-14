import SwiftUI

/// Per-app detail form inside Settings → Apps: header, category assignment,
/// override pickers, optional browser site rules, and removal action.
struct AppOverrideDetailForm: View {
    @Environment(AppDependencies.self) private var dependencies
    let override: AppOverride
    let category: Binding<AppCategory>
    let onRemove: () -> Void

    var body: some View {
        Form {
            Section {
                AppDetailHeader(bundleID: override.bundleID)
                    .settingsAnchor(.apps, "App detail")
            }
            Section {
                Picker("Category", selection: category) {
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
                .settingsAnchor(.apps, override.urlOverrides.isEmpty ? "Dictation for this site" : "Site rule fallback")
            }
            Section {
                Button(role: .destructive, action: onRemove) {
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
}

private struct AppDetailHeader: View {
    let bundleID: String
    @State private var loadedName: (bundleID: String, name: String)?

    private var displayName: String {
        if let loadedName, loadedName.bundleID == bundleID {
            return loadedName.name
        }
        return InstalledApplicationDirectory.cachedDisplayName(forBundleID: bundleID)
    }

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(bundleID: bundleID, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.headline)
                Text(bundleID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: bundleID) {
            let targetID = bundleID
            _ = await InstalledApplicationDirectory.loadAll()
            guard !Task.isCancelled, targetID == bundleID else { return }
            loadedName = (targetID, InstalledApplicationDirectory.cachedDisplayName(forBundleID: targetID))
        }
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
        return dependencies.settings.overrideSelectableEngines(including: current)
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
