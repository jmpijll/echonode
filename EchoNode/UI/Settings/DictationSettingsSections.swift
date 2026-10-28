import SwiftUI

/// The dictation language and the offer to switch it.
struct LanguageSections: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let suggestNote = Text(
            """
            When a dictation is clearly in another language, the pill offers a one-click switch after it \
            has been inserted. Only for dictations of five words or more, at most once per language per \
            day, and only for languages the current Speech Engine can transcribe. What was typed stays as \
            it is.
            """
        )

        Section {
            Picker("Language", selection: $settings.dictationLanguage) {
                ForEach(DictationLanguage.selectable) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .settingsAnchor(.dictation, "Language")
            Text("Auto-detect works well for most speech; pick a language to speed up recognition or fix misdetection.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle(isOn: $settings.languageSuggestionEnabled) {
                InfoLabel("Suggest switching language", suggestNote)
            }
            .settingsAnchor(.dictation, "Suggest switching language")
        }
    }
}

/// Recognition of quiet speech.
struct WhisperSection: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let note = Text(
            """
            Detects quiet or whispered speech that would otherwise be missed entirely. Turn this on before \
            dictating quietly in a shared space — leaving it on all the time may pick up more background \
            noise as speech.
            """
        )

        Section {
            Toggle(isOn: $settings.whisperModeEnabled) {
                InfoLabel("Recognize whispered speech", note)
            }
            .settingsAnchor(.dictation, "Recognize whispered speech")
        }
    }
}
