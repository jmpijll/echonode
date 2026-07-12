import SwiftData
import SwiftUI

/// Per-app overrides (M8) — a bundle identifier can disable dictation
/// entirely, or override cleanup intensity / transcription engine /
/// language independent of the global default and M6's per-category tone.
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
                    TextField("App identifier (e.g. com.apple.mail)", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                        .help("Find this in Finder: right-click the app → Get Info, or search “[app name] bundle identifier.”")
                    Button("Add", action: addOverride)
                        .disabled(trimmedBundleID.isEmpty)
                }
            }

            ForEach(overrides) { override in
                Section(override.bundleID) {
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
            get: { override.transcriptionEngine.flatMap(TranscriptionEngineKind.init) },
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
