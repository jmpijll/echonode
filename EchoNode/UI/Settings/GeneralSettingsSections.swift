import SwiftUI

/// The first rows of Settings → General: startup, sound and muting.
struct StartupRows: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Toggle(
            "Launch EchoNode at login",
            isOn: Binding(
                get: { dependencies.launchAtLogin.isEnabled },
                set: { dependencies.launchAtLogin.setEnabled($0) }
            )
        )
        .settingsAnchor(.general, "Launch EchoNode at login")
        .onAppear { dependencies.launchAtLogin.refresh() }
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
    }
}

/// The ranked microphone list.
struct MicrophoneSection: View {
    var body: some View {
        Section {
            MicrophoneRankingRows()
        } header: {
            InfoLabel("Microphone", MicrophoneRankingRows.note)
        }
        .settingsAnchor(.general, "Microphone")
    }
}
