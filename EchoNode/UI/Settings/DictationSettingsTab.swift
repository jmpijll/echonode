import FoundationModels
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
                if settings.hotkeyMode == .pushToTalk {
                    Text("Recording runs while the key is held down and stops when you release it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Press once to start recording, press again to stop.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
                    """
                    Tip: set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” \
                    so macOS dictation does not open alongside EchoNode.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Use a spare mouse button", isOn: $settings.mouseButtonEnabled)
                if settings.mouseButtonEnabled {
                    Picker("Button", selection: $settings.mouseButtonNumber) {
                        ForEach(Array(3 ... 8), id: \.self) { number in
                            Text("Button \(String(number))").tag(number)
                        }
                    }
                    if !dependencies.hotkeys.isMouseButtonMonitorActive {
                        Label {
                            Text("This also needs Accessibility access. Grant it via Setup & Permissions in the menu bar.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                        }
                        .font(.callout)
                    }
                }
                Text(
                    """
                    Hold the button to record, just like the Fn key above — release to stop. Left, right, and \
                    middle click stay reserved for their normal use; only extra side/back buttons are offered here.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                // The KeyboardShortcuts package's own unbound-state
                // placeholder text truncates in Dutch translation — its
                // recorder control has a hardcoded 130pt internal width
                // (`RecorderCocoa.minimumWidth`, private, no public
                // override) that doesn't grow even inside a wider SwiftUI
                // `.frame()` (tried and confirmed live, M13 review). Not
                // fixable from this app's code short of forking the
                // dependency — tracked as a known limitation, not silently
                // dropped.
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
                KeyboardShortcuts.Recorder("Command Mode shortcut", name: .commandMode)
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
                KeyboardShortcuts.Recorder("Show/hide shortcut", name: .scratchpad)
                Text("Opens a small floating notepad — dictate or use Command Mode in it just like any other text field.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
