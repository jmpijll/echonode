import SwiftUI

/// General preferences that exist today; later milestones extend this tab.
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
            Text("EchoNode lives in the menu bar — starting it at login keeps dictation always one key away.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Toggle("Play a sound when recording starts and stops", isOn: $settings.soundFeedbackEnabled)
        }
        .formStyle(.grouped)
        .onAppear { dependencies.launchAtLogin.refresh() }
    }
}
