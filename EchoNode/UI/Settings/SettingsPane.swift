import SwiftUI

/// The panes that are one grouped form of section views: General, Dictation,
/// Cleanup and Words. Apps and Library have their own tab views.
struct SettingsPane: View {
    let tab: SettingsTab

    var body: some View {
        Form {
            switch tab {
            case .general:
                StartupRows()
                MicrophoneSection()
                AboutSection()
            case .dictation:
                DictationShortcutSections()
                LanguageSections()
                WhisperSection()
                UncertainWordsSection()
                TranslationSection()
                VoiceLockSection()
                SpeechEngineSections()
            case .cleanup:
                CleanupPolishSections()
                CommandModeSections()
                ScratchpadSection()
                TransformsSections()
            case .words:
                VocabularySections()
                DictionarySections()
            case .apps, .library:
                EmptyView()
            }
        }
        .formStyle(.grouped)
    }
}
