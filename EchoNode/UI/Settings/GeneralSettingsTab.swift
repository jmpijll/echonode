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
                    MicrophoneRankingRows()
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
