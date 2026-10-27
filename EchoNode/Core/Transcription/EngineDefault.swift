import Foundation

/// Which Speech Engine a launch starts on when none has been chosen.
///
/// The engine key is written only when a user picks an engine, so an install
/// that never opened the picker has no key and used to fall back to the code
/// default. Changing that default would move those installs to a different
/// model on update, so the first launch under it pins them to what they were
/// running and records the answer in the key, which ends the migration.
///
/// `SettingsStore.init` calls this before any other migration, because those
/// write and remove keys and would make an untouched install look used (or an
/// old one look unused).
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

    /// Keys earlier versions wrote and a later one renamed or removed. An old
    /// install that was last used on such a version can have nothing else.
    private static let legacyKeys = [
        "appleSpeechStreamingModelReady", "appleSpeechStreamingModelDirectoryPath", "preferLiveTextEngines"
    ] + UncertainWordsMode.LegacyKeys.all + MicrophoneRanking.LegacyKeys.all

    /// KeyboardShortcuts keeps a recorded shortcut under `KeyboardShortcuts_<name>`
    /// in the standard defaults. The scratchpad shortcut is left out: it has an
    /// initial value that the library writes by itself the first time the name
    /// is touched, so a fresh install has it.
    private static let shortcutKeys = ["KeyboardShortcuts_dictation", "KeyboardShortcuts_commandMode"]

    /// An install with any setting stored was used on a version before the
    /// default changed. Presence is what counts: `object(forKey:)`, so a flag
    /// stored as `false` still does.
    private static func predatesDefaultChange(_ defaults: UserDefaults) -> Bool {
        (SettingsStore.Keys.all + legacyKeys + shortcutKeys).contains { defaults.object(forKey: $0) != nil }
    }
}
