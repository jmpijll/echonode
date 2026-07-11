import SwiftUI

@main
struct EchoNodeApp: App {
    @State private var dependencies = AppDependencies()

    var body: some Scene {
        MenuBarExtra("EchoNode", systemImage: "waveform") {
            MenuBarView()
                .environment(dependencies)
        }

        Settings {
            SettingsView()
                .environment(dependencies)
        }
    }
}
