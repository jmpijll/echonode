import Foundation
import Observation

/// Observable wrapper around UserDefaults for simple app preferences.
///
/// Properties mirror their persisted value and write through on change.
/// The backing `UserDefaults` is injectable so tests use their own suite.
@MainActor @Observable final class SettingsStore {
    nonisolated enum Keys {
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let hotkeyMode = "hotkeyMode"
        static let fnKeyEnabled = "fnKeyEnabled"
    }

    private let defaults: UserDefaults

    /// Set when the user finishes (or skips) onboarding; gates the
    /// first-launch presentation of the onboarding window.
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    /// Hold-to-talk vs. toggle behavior of the dictation hotkeys.
    var hotkeyMode: HotkeyMode {
        didSet { defaults.set(hotkeyMode.rawValue, forKey: Keys.hotkeyMode) }
    }

    /// Whether the Fn (Globe) key starts dictation (on by default, Wispr-style).
    var fnKeyEnabled: Bool {
        didSet { defaults.set(fnKeyEnabled, forKey: Keys.fnKeyEnabled) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        hotkeyMode = defaults.string(forKey: Keys.hotkeyMode).flatMap(HotkeyMode.init) ?? .pushToTalk
        fnKeyEnabled = defaults.object(forKey: Keys.fnKeyEnabled) as? Bool ?? true
    }
}
