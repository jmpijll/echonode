import Foundation
import Observation

/// Observable wrapper around UserDefaults for simple app preferences.
///
/// Properties mirror their persisted value and write through on change.
/// The backing `UserDefaults` is injectable so tests use their own suite.
@MainActor @Observable final class SettingsStore {
    nonisolated enum Keys {
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
    }

    private let defaults: UserDefaults

    /// Set when the user finishes (or skips) onboarding; gates the
    /// first-launch presentation of the onboarding window.
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
    }
}
