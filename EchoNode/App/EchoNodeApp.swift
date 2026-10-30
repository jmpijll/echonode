import FluidAudio
import SwiftUI

/// The process entry point. Under XCTest the app must not start: composing
/// `AppDependencies` runs migrations, event taps, launch recovery and model
/// preparation against the owner's real state. Deciding here, before any
/// `EchoNodeApp` exists, means no later startup code can bypass the guard.
@main
enum EchoNodeLauncher {
    static func main() {
        if AppInfo.isHostedByTests {
            TestHostApp.main()
            return
        }
        #if DEBUG
            if CommandLine.arguments.contains(ModelWarmthRun.argument) {
                ModelWarmthRun.main()
            }
            if CommandLine.arguments.contains(LatencyRun.argument) {
                LatencyRun.main()
            }
        #endif
        EchoNodeApp.main()
    }
}

/// What the test host runs instead of the app: no dependencies, no menu-bar
/// extra and no windows.
private struct TestHostApp: App {
    var body: some Scene {
        Settings { EmptyView() }
    }
}

struct EchoNodeApp: App {
    @NSApplicationDelegateAdaptor(EchoNodeAppDelegate.self) private var appDelegate
    @State private var dependencies = EchoNodeApp.makeDependencies()

    init() {
        // FluidAudio's debug lines include recognised words. Only warnings
        // and errors may reach the console or the unified log.
        AppLogger.minimumLevel = .warning
    }

    private static func makeDependencies() -> AppDependencies {
        #if DEBUG
            if let screenshotRun = ScreenshotRun.fromLaunchArguments() {
                screenshotRun.start()
                return screenshotRun.dependencies
            }
        #endif
        return AppDependencies()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(dependencies)
                // Needed for the Transforms submenu's `@Query` — every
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
