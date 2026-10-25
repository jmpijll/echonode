import SwiftUI

@main
struct EchoNodeApp: App {
    @NSApplicationDelegateAdaptor(EchoNodeAppDelegate.self) private var appDelegate
    @State private var dependencies = AppDependencies()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(dependencies)
                // Needed for the Transforms submenu's `@Query` (M16) — every
                // other SwiftData-backed list lived only in Settings before this.
                .modelContainer(dependencies.modelContainer)
        } label: {
            MenuBarIcon(appState: dependencies.appState, permissions: dependencies.permissions)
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
