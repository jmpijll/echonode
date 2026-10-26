import Foundation

/// Which Speech Engine a launch starts on when none has been chosen.
///
/// The engine key is written only when a user picks an engine, so an install
/// that never opened the picker has no key and used to fall back to the code
/// default. Changing that default would move those installs to a different
/// model on update, so the first launch under it pins them to what they were
/// running and records the answer in the key, which ends the migration.
nonisolated enum EngineDefault {
    /// What a fresh install starts on.
    static let forNewInstalls = TranscriptionEngineKind.parakeetUltra

    /// What an install that predates `forNewInstalls` was running by default.
    static let forExistingInstalls = TranscriptionEngineKind.parakeet

    /// The stored engine, or on the first launch without one the default for
    /// this install, which is then stored. A stored value this build does not
    /// know (a downgrade) reads as `forExistingInstalls` and is left alone.
    static func resolve(in defaults: UserDefaults) -> TranscriptionEngineKind {
        let key = SettingsStore.Keys.transcriptionEngine
        if let stored = defaults.string(forKey: key) {
            return TranscriptionEngineKind(persisted: stored) ?? forExistingInstalls
        }
        let engine = predatesDefaultChange(defaults) ? forExistingInstalls : forNewInstalls
        defaults.set(engine.rawValue, forKey: key)
        return engine
    }

    private static let modelReadyKeys = [
        SettingsStore.Keys.parakeetModelReady, SettingsStore.Keys.parakeetUltraModelReady,
        SettingsStore.Keys.whisperModelReady, SettingsStore.Keys.nemotronStreamingModelReady,
        SettingsStore.Keys.appleSpeechModelReady
    ]

    /// An install that finished onboarding, or got far enough in it to record
    /// a model download, was already running on the old default.
    private static func predatesDefaultChange(_ defaults: UserDefaults) -> Bool {
        if defaults.bool(forKey: SettingsStore.Keys.hasCompletedOnboarding) {
            return true
        }
        return modelReadyKeys.contains { defaults.object(forKey: $0) != nil }
    }
}
