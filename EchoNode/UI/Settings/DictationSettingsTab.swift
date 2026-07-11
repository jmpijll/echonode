import KeyboardShortcuts
import SwiftUI

/// Hotkey and language configuration for the dictation loop.
struct DictationSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Hotkey behavior", selection: $settings.hotkeyMode) {
                    ForEach(HotkeyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(
                    settings.hotkeyMode == .pushToTalk
                        ? "Recording runs while the key is held down and stops when you release it."
                        : "Press once to start recording, press again to stop."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Use the Fn (Globe) key", isOn: $settings.fnKeyEnabled)
                if settings.fnKeyEnabled, !dependencies.hotkeys.isFnMonitorActive {
                    Label {
                        Text("The Fn key needs Accessibility access. Grant it via Setup & Permissions in the menu bar.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                    }
                    .font(.callout)
                }
                Text(
                    "Tip: set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” "
                        + "so macOS dictation does not open alongside EchoNode."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                KeyboardShortcuts.Recorder("Custom shortcut", name: .dictation)
                Text("An additional shortcut that works even without the Fn key or Accessibility access.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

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
        }
        .formStyle(.grouped)
    }
}
