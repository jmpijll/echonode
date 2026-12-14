import SwiftUI

/// A browser's site rules: each collapsed to its pattern, then the add row.
struct SiteRulesRows: View {
    let override: AppOverride
    let store: AppOverrideStore

    var body: some View {
        Text("A rule for a specific site wins over this app's own settings above.")
            .font(.caption)
            .foregroundStyle(.secondary)
        let destination = Self.searchDestination(override.urlOverrides.map(\.urlPattern))
        ForEach(override.urlOverrides.sorted { $0.urlPattern < $1.urlPattern }) { rule in
            URLOverrideRow(rule: rule, appOverride: override, store: store, isSearchDestination: rule.urlPattern == destination)
        }
        AddURLOverrideRow(appOverride: override, store: store)
    }

    static func searchDestination(_ patterns: [String]) -> String? {
        patterns.min()
    }
}

/// One site rule, collapsed to its pattern by default — a user with several
/// rules would otherwise face a Toggle + 3 Pickers per rule all expanded at
/// once, the same "watch tab height grow" concern every other Settings tab
/// already has to mind.
private struct URLOverrideRow: View {
    let rule: URLOverride
    let appOverride: AppOverride
    let store: AppOverrideStore
    let isSearchDestination: Bool
    @Environment(AppDependencies.self) private var dependencies
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(rule.urlPattern, isExpanded: $isExpanded) {
            if isSearchDestination {
                Toggle("Disable dictation for this site", isOn: isDisabledBinding)
                    .settingsAnchor(.apps, "Disable dictation for this site")
            } else {
                Toggle("Disable dictation for this site", isOn: isDisabledBinding)
            }
            Picker("Cleanup intensity", selection: cleanupIntensityBinding) {
                Text("Inherit").tag(CleanupIntensity?.none)
                ForEach(CleanupIntensity.allCases, id: \.self) { level in
                    Text(level.displayName).tag(Optional(level))
                }
            }
            Picker("Speech Engine", selection: transcriptionEngineBinding) {
                Text("Inherit").tag(TranscriptionEngineKind?.none)
                ForEach(selectableEngines, id: \.self) { engine in
                    Text(engine.displayName).tag(Optional(engine))
                }
            }
            Picker("Language", selection: languageBinding) {
                Text("Inherit").tag(DictationLanguage?.none)
                ForEach(DictationLanguage.selectable) { language in
                    Text(language.displayName).tag(Optional(language))
                }
            }
            Button(role: .destructive) {
                store.deleteURLOverride(rule, from: appOverride)
            } label: {
                Label("Remove site rule", systemImage: "trash")
            }
        }
        .onAppear { revealSearchTarget() }
        .onChange(of: dependencies.microphoneSectionRequest.count) { revealSearchTarget() }
    }

    private func revealSearchTarget() {
        let request = dependencies.microphoneSectionRequest
        if isSearchDestination, request.isPending, request.target == SettingsAnchor(tab: .apps, label: "Disable dictation for this site") {
            isExpanded = true
        }
    }

    private var isDisabledBinding: Binding<Bool> {
        Binding(
            get: { rule.isDisabled ?? false },
            set: { newValue in
                store.updateURLOverride(on: appOverride, pattern: rule.urlPattern) { $0.isDisabled = newValue ? true : nil }
            }
        )
    }

    private var selectableEngines: [TranscriptionEngineKind] {
        let current = rule.transcriptionEngine.flatMap(TranscriptionEngineKind.init(persisted:))
        return dependencies.settings.selectableEngines(including: current)
    }

    private var cleanupIntensityBinding: Binding<CleanupIntensity?> {
        Binding(
            get: { rule.cleanupIntensity.flatMap(CleanupIntensity.init) },
            set: { newValue in
                store.updateURLOverride(on: appOverride, pattern: rule.urlPattern) { $0.cleanupIntensity = newValue?.rawValue }
            }
        )
    }

    private var transcriptionEngineBinding: Binding<TranscriptionEngineKind?> {
        Binding(
            get: { rule.transcriptionEngine.flatMap(TranscriptionEngineKind.init(persisted:)) },
            set: { newValue in
                store.updateURLOverride(on: appOverride, pattern: rule.urlPattern) { $0.transcriptionEngine = newValue?.rawValue }
            }
        )
    }

    private var languageBinding: Binding<DictationLanguage?> {
        Binding(
            get: { rule.hasLanguageOverride ? DictationLanguage(isoCode: rule.languageISOCode) : nil },
            set: { newValue in
                store.updateURLOverride(on: appOverride, pattern: rule.urlPattern) {
                    $0.hasLanguageOverride = newValue != nil
                    $0.languageISOCode = newValue?.isoCode
                }
            }
        )
    }
}

/// Add-row for a new site rule — "Detect Current URL" fills the pattern
/// field with the given browser's actual current tab host, so the user
/// never has to guess the exact string to type (or get tripped up by
/// http/https, "www.", or a trailing slash); it doubles as a live check
/// that URL detection and Automation permission both actually work for
/// this browser, without a separate permission-status UI.
private struct AddURLOverrideRow: View {
    let appOverride: AppOverride
    let store: AppOverrideStore

    @State private var pattern = ""
    @State private var detectionFailed = false

    var body: some View {
        HStack {
            TextField("Site (e.g. \u{201C}mail.google.com\u{201D})", text: $pattern)
                .textFieldStyle(.roundedBorder)
            Button("Detect Current URL", action: detectCurrentURL)
                .settingsAnchor(.apps, "Detect Current URL")
            Button("Add", action: addRule)
                .disabled(AppOverrideStore.normalizedHostPattern(pattern) == nil)
        }
        if detectionFailed {
            Text("Couldn't detect a site — bring \(appName) to the front with a page open, then try again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func detectCurrentURL() {
        guard let url = BrowserURLReader.currentURL(forBundleID: appOverride.bundleID),
              let host = URLComponents(string: url)?.host
        else {
            detectionFailed = true
            return
        }
        detectionFailed = false
        pattern = host
    }

    private func addRule() {
        guard let normalized = AppOverrideStore.normalizedHostPattern(pattern) else { return }
        store.updateURLOverride(on: appOverride, pattern: normalized) { _ in }
        pattern = ""
    }

    private var appName: String {
        InstalledApplicationDirectory.displayName(forBundleID: appOverride.bundleID)
    }
}
