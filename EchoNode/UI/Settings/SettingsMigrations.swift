import Foundation

/// Ordered one-time migrations and legacy-key resolution run by
/// `SettingsStore.init` before stored properties are populated.
///
/// Order matters: `EngineDefault.resolve` MUST run first, before any other
/// migration writes or deletes keys — otherwise a fresh install would look
/// previously used, or an upgrade that only carried a legacy key would look
/// fresh.
enum SettingsMigrations {
    nonisolated struct Result: Equatable {
        let transcriptionEngine: TranscriptionEngineKind
        let showExperimentalEngines: Bool
        let fnKeyMode: HotkeyMode
        let keyboardShortcutMode: HotkeyMode
        let mouseButtonMode: HotkeyMode
        let primaryHotkeySource: HotkeySource
        let microphoneRanking: [RankedMicrophone]
        let uncertainWordsMode: UncertainWordsMode
    }

    static func run(
        in defaults: UserDefaults,
        hasCustomShortcut: () -> Bool,
        connectedDevices: () -> [AudioInputDevice]
    ) -> Result {
        typealias Keys = SettingsStore.Keys

        // 1. Engine default MUST run before any other migration writes or removes a key.
        let resolvedEngine = EngineDefault.resolve(in: defaults)

        // 2. Migrate legacy uncertain-words toggles and microphone keys once.
        UncertainWordsMode.migrateLegacyToggles(in: defaults, key: Keys.uncertainWordsMode)
        MicrophoneRanking.migrateLegacySettings(
            in: defaults,
            key: Keys.microphoneRanking,
            connectedDevices: connectedDevices
        )

        // 3. Per-source hotkey modes fall back to the legacy single global key.
        let legacyHotkeyMode = defaults.string(forKey: Keys.hotkeyMode).flatMap(HotkeyMode.init)
        let fnKeyMode = defaults.string(forKey: Keys.fnKeyMode).flatMap(HotkeyMode.init)
            ?? legacyHotkeyMode ?? .pushToTalk
        let keyboardShortcutMode = defaults.string(forKey: Keys.keyboardShortcutMode).flatMap(HotkeyMode.init)
            ?? legacyHotkeyMode ?? .pushToTalk
        let mouseButtonMode = defaults.string(forKey: Keys.mouseButtonMode).flatMap(HotkeyMode.init)
            ?? legacyHotkeyMode ?? .pushToTalk

        // 4. Primary shortcut source: derive once from the existing hotkey setup
        // when absent; an unknown stored value falls back without being overwritten.
        let fnEnabled = defaults.object(forKey: Keys.fnKeyEnabled) as? Bool ?? true
        let mouseEnabled = defaults.bool(forKey: Keys.mouseButtonEnabled)
        let primaryHotkeySource: HotkeySource
        if let stored = defaults.string(forKey: Keys.primaryHotkeySource).flatMap(HotkeySource.init(rawValue:)) {
            primaryHotkeySource = stored
        } else {
            let derived = HotkeySource.initialPrimary(
                fnEnabled: fnEnabled,
                customShortcutSet: hasCustomShortcut(),
                mouseButtonEnabled: mouseEnabled
            )
            if defaults.object(forKey: Keys.primaryHotkeySource) == nil {
                defaults.set(derived.rawValue, forKey: Keys.primaryHotkeySource)
            }
            primaryHotkeySource = derived
        }

        // 5. Reveal experimental engines if saved on or if the user already has one active.
        let showExperimentalEngines = defaults.bool(forKey: Keys.showExperimentalEngines)
            || resolvedEngine.isExperimental

        let microphoneRanking = MicrophoneRanking.decode(
            defaults.array(forKey: Keys.microphoneRanking) as? [[String: String]] ?? []
        )
        let uncertainWordsMode = defaults.string(forKey: Keys.uncertainWordsMode)
            .flatMap(UncertainWordsMode.init) ?? .off

        return Result(
            transcriptionEngine: resolvedEngine,
            showExperimentalEngines: showExperimentalEngines,
            fnKeyMode: fnKeyMode,
            keyboardShortcutMode: keyboardShortcutMode,
            mouseButtonMode: mouseButtonMode,
            primaryHotkeySource: primaryHotkeySource,
            microphoneRanking: microphoneRanking,
            uncertainWordsMode: uncertainWordsMode
        )
    }
}
