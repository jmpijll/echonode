import FoundationModels
import SwiftUI

/// Hotkey and language configuration for the dictation loop.
struct DictationSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            DictationShortcutSections()

            Section {
                Picker("Language", selection: $settings.dictationLanguage) {
                    ForEach(DictationLanguage.selectable) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                Text("Auto-detect works well for most speech; pick a language to speed up recognition or fix misdetection.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Recognize whispered speech", isOn: $settings.whisperModeEnabled)
                Text(
                    """
                    Detects quiet or whispered speech that would otherwise be missed entirely. Turn this on before \
                    dictating quietly in a shared space — leaving it on all the time may pick up more background \
                    noise as speech.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section("Command Mode") {
                RecordedShortcutRow(title: "Command Mode shortcut", name: .commandMode, purpose: .commandMode)
                Text(
                    """
                    Select text and speak an instruction to rewrite it — or speak with nothing selected to \
                    generate text inline. Always hold-to-talk, and separate from the dictation shortcut above.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                if case .unavailable = SystemLanguageModel.default.availability {
                    Label(
                        "Command Mode needs Apple Intelligence, which is currently unavailable.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.yellow)
                    .font(.callout)
                }
            }

            Section("Scratchpad") {
                RecordedShortcutRow(title: "Show/hide shortcut", name: .scratchpad, purpose: .scratchpad)
                Text("Opens a small floating notepad — dictate or use Command Mode in it just like any other text field.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
