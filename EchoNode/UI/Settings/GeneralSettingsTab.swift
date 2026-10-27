import SwiftUI

/// Startup, sound and microphone preferences, then the Advanced features and
/// the About block.
struct GeneralSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Toggle(
                "Launch EchoNode at login",
                isOn: Binding(
                    get: { dependencies.launchAtLogin.isEnabled },
                    set: { dependencies.launchAtLogin.setEnabled($0) }
                )
            )
            .settingsAnchor(.general, "Launch EchoNode at login")
            Text("EchoNode lives in the menu bar — starting it at login keeps dictation always one key away.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Toggle("Play a sound when recording starts and stops", isOn: $settings.soundFeedbackEnabled)
                .settingsAnchor(.general, "Play a sound when recording starts and stops")

            Toggle("Mute system audio while dictating", isOn: $settings.muteSystemAudioWhileDictating)
                .settingsAnchor(.general, "Mute system audio while dictating")
            Text("Prevents background music or video from bleeding into the microphone recording.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Section("Microphone") {
                MicrophoneRankingRows()
            }
            .settingsAnchor(.general, "Microphone")

            AdvancedSettingsSections()
            AboutSection()
        }
        .formStyle(.grouped)
        .onAppear { dependencies.launchAtLogin.refresh() }
    }
}
