import SwiftData
import SwiftUI

/// Per-app overrides (M8) — a bundle identifier can disable dictation
/// entirely, or override cleanup intensity / transcription engine /
/// language independent of the global default and M6's per-category tone.
/// Recognized browsers (M19, `BrowserURLReader`) additionally get nested
/// site rules that win over the app's own override for a matching URL.
struct AppOverridesSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \AppOverride.bundleID) private var overrides: [AppOverride]

    @State private var newBundleID = ""

    var body: some View {
        Form {
            Section {
                Text(
                    """
                    Customize how EchoNode behaves in specific apps — for example, always transcribe in German \
                    for a messaging app, or turn dictation off entirely inside a game.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                Text(
                    """
                    Switching to a transcription mode you haven't used before downloads what it needs the first \
                    time you dictate into that app — check the Transcription tab beforehand if you'd rather see the progress.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                HStack {
                    AppPickerField(bundleID: $newBundleID)
                    Button("Add", action: addOverride)
                        .disabled(trimmedBundleID.isEmpty)
                }
            }

            ForEach(overrides) { override in
                Section(InstalledApplicationDirectory.displayName(forBundleID: override.bundleID)) {
                    AppOverrideRow(override: override, store: dependencies.appOverrides)
                    Button(role: .destructive) {
                        dependencies.appOverrides.delete(override)
                    } label: {
                        Label("Remove override", systemImage: "trash")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addOverride() {
        dependencies.appOverrides.update(bundleID: trimmedBundleID) { _ in }
        newBundleID = ""
    }

    private var trimmedBundleID: String {
        newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct AppOverrideRow: View {
    let override: AppOverride
    let store: AppOverrideStore

    var body: some View {
        Toggle("Disable dictation for this app", isOn: isDisabledBinding)
        Picker("Cleanup intensity", selection: cleanupIntensityBinding) {
            Text("Global default").tag(CleanupIntensity?.none)
            ForEach(CleanupIntensity.allCases, id: \.self) { level in
                Text(level.displayName).tag(Optional(level))
            }
        }
        Picker("Transcription mode", selection: transcriptionEngineBinding) {
            Text("Global default").tag(TranscriptionEngineKind?.none)
            ForEach(TranscriptionEngineKind.allCases, id: \.self) { engine in
                Text(engine.displayName).tag(Optional(engine))
            }
        }
        Picker("Language", selection: languageBinding) {
            Text("Global default").tag(DictationLanguage?.none)
            ForEach(DictationLanguage.selectable) { language in
                Text(language.displayName).tag(Optional(language))
            }
        }

        if BrowserURLReader.isKnownBrowser(override.bundleID) {
            Divider()
            Text("Site Rules")
                .font(.subheadline.weight(.semibold))
            Text("A rule for a specific site wins over this app's own settings above.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(override.urlOverrides.sorted { $0.urlPattern < $1.urlPattern }) { rule in
                URLOverrideRow(rule: rule, appOverride: override, store: store)
            }
            AddURLOverrideRow(appOverride: override, store: store)
        }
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

/// One site rule, collapsed to its pattern by default — a user with several
/// rules would otherwise face a Toggle + 3 Pickers per rule all expanded at
/// once, the same "watch tab height grow" concern every other Settings tab
/// already has to mind.
private struct URLOverrideRow: View {
    let rule: URLOverride
    let appOverride: AppOverride
    let store: AppOverrideStore

    var body: some View {
        DisclosureGroup(rule.urlPattern) {
            Toggle("Disable dictation for this site", isOn: isDisabledBinding)
            Picker("Cleanup intensity", selection: cleanupIntensityBinding) {
                Text("Inherit").tag(CleanupIntensity?.none)
                ForEach(CleanupIntensity.allCases, id: \.self) { level in
                    Text(level.displayName).tag(Optional(level))
                }
            }
            Picker("Transcription mode", selection: transcriptionEngineBinding) {
                Text("Inherit").tag(TranscriptionEngineKind?.none)
                ForEach(TranscriptionEngineKind.allCases, id: \.self) { engine in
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
    }

    private var isDisabledBinding: Binding<Bool> {
        Binding(
            get: { rule.isDisabled ?? false },
            set: { newValue in store.updateURLOverride(on: appOverride, pattern: rule.urlPattern) { $0.isDisabled = newValue } }
        )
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
            Button("Add", action: addRule)
                .disabled(trimmedPattern.isEmpty)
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
        store.updateURLOverride(on: appOverride, pattern: trimmedPattern) { _ in }
        pattern = ""
    }

    private var trimmedPattern: String {
        pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var appName: String {
        InstalledApplicationDirectory.displayName(forBundleID: appOverride.bundleID)
    }
}
