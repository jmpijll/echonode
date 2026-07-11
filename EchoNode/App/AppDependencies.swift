import Observation

/// Composition root: every service is constructed once here and handed to views
/// via the SwiftUI environment. Tests build their own instances instead of
/// reaching for globals.
@MainActor @Observable final class AppDependencies {
    let appState = AppState()
    let settings = SettingsStore()
    let permissions = PermissionsService()
    let launchAtLogin = LaunchAtLoginService()
}
