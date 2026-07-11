import SwiftUI

@main
struct EchoNodeApp: App {
    @State private var dependencies = AppDependencies()

    var body: some Scene {
        MenuBarExtra("EchoNode", systemImage: "waveform") {
            MenuBarView()
                .environment(dependencies)
        }

        // Presented automatically on first launch only; afterwards it stays
        // reachable from the menu bar ("Setup & Permissions…").
        Window("Welcome to EchoNode", id: WindowID.onboarding) {
            OnboardingView()
                .environment(dependencies)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(dependencies.settings.hasCompletedOnboarding ? .suppressed : .presented)

        Settings {
            SettingsView()
                .environment(dependencies)
                .modelContainer(dependencies.modelContainer)
        }
    }
}

/// Identifiers for `Window` scenes, used with `openWindow(id:)`.
enum WindowID {
    static let onboarding = "onboarding"
}
