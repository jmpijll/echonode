import SwiftUI

/// Startup, sound and microphone preferences, then the Advanced features and
/// the About block.
struct GeneralSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        ScrollViewReader { proxy in
            Form {
                Toggle(
                    "Launch EchoNode at login",
                    isOn: Binding(
                        get: { dependencies.launchAtLogin.isEnabled },
                        set: { dependencies.launchAtLogin.setEnabled($0) }
                    )
                )
                Text("EchoNode lives in the menu bar — starting it at login keeps dictation always one key away.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Toggle("Play a sound when recording starts and stops", isOn: $settings.soundFeedbackEnabled)

                Toggle("Mute system audio while dictating", isOn: $settings.muteSystemAudioWhileDictating)
                Text("Prevents background music or video from bleeding into the microphone recording.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Section("Microphone") {
                    Picker("Input device", selection: $settings.preferredInputDeviceUID) {
                        Text("System Default").tag(String?.none)
                        ForEach(AudioInputDeviceDirectory.availableInputDevices()) { device in
                            Text(device.name).tag(Optional(device.uid))
                        }
                    }
                    if settings.preferredInputDeviceUID == nil {
                        Toggle("Prefer built-in microphone", isOn: $settings.preferBuiltInMicrophone)
                        Text(
                            """
                            If a Bluetooth headset becomes your Mac's default input, this switches to the built-in \
                            microphone instead — Bluetooth input often drops call quality and hurts transcription accuracy.
                            """
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }
                .id(Self.microphoneSectionID)

                AdvancedSettingsSections()
                AboutSection()
            }
            .formStyle(.grouped)
            .onAppear {
                dependencies.launchAtLogin.refresh()
                if dependencies.microphoneSectionRequest.isPending {
                    scrollToMicrophoneSection(proxy)
                }
            }
            .onChange(of: dependencies.microphoneSectionRequest.count) {
                scrollToMicrophoneSection(proxy)
            }
        }
    }

    private static let microphoneSectionID = "microphoneSection"

    /// Deferred one turn so a pane that is just appearing has laid out first.
    private func scrollToMicrophoneSection(_ proxy: ScrollViewProxy) {
        dependencies.microphoneSectionRequest.consume()
        Task { @MainActor in
            proxy.scrollTo(Self.microphoneSectionID, anchor: .top)
        }
    }
}
