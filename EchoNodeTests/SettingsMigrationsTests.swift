@testable import EchoNode
import Foundation
import Testing

@MainActor
struct SettingsMigrationsTests {
    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private let builtIn = AudioInputDevice(
        id: 1, uid: "built-in-uid", name: "MacBook Pro Microphone", isBuiltIn: true, isVirtual: false
    )
    private let usb = AudioInputDevice(
        id: 2, uid: "usb-uid", name: "Studio USB", isBuiltIn: false, isVirtual: false
    )

    @Test func mixedVersionDefaultsRespectMigrationPrecedence() throws {
        let defaults = try makeDefaults()
        // Mixed legacy + partial modern settings from an upgrading install.
        defaults.set(HotkeyMode.toggle.rawValue, forKey: SettingsStore.Keys.hotkeyMode)
        defaults.set(HotkeyMode.hybrid.rawValue, forKey: SettingsStore.Keys.fnKeyMode)
        defaults.set(false, forKey: SettingsStore.Keys.fnKeyEnabled)
        defaults.set(true, forKey: SettingsStore.Keys.mouseButtonEnabled)
        defaults.set(true, forKey: UncertainWordsMode.LegacyKeys.highlight)
        defaults.set(true, forKey: UncertainWordsMode.LegacyKeys.review)
        defaults.set("usb-uid", forKey: MicrophoneRanking.LegacyKeys.preferredDeviceUID)
        defaults.set(true, forKey: MicrophoneRanking.LegacyKeys.preferBuiltIn)

        let result = SettingsMigrations.run(
            in: defaults,
            hasCustomShortcut: { false },
            connectedDevices: { [builtIn, usb] }
        )

        // Engine resolved first: legacy keys prove existing install → Parakeet v3.
        #expect(result.transcriptionEngine == .parakeet)
        #expect(!result.showExperimentalEngines)
        // Strictest legacy uncertain-words toggle wins (review > highlight) and legacy keys are removed.
        #expect(result.uncertainWordsMode == .reviewBeforeInserting)
        #expect(defaults.object(forKey: UncertainWordsMode.LegacyKeys.highlight) == nil)
        #expect(defaults.object(forKey: UncertainWordsMode.LegacyKeys.review) == nil)
        // Preferred device wins over preferBuiltIn, followed by system default, and legacy keys are removed.
        #expect(result.microphoneRanking == [RankedMicrophone(uid: "usb-uid", name: "Studio USB"), .systemDefault])
        #expect(defaults.object(forKey: MicrophoneRanking.LegacyKeys.preferredDeviceUID) == nil)
        #expect(defaults.object(forKey: MicrophoneRanking.LegacyKeys.preferBuiltIn) == nil)
        // Per-source hotkey mode wins over legacy global; unset sources inherit legacy global.
        #expect(result.fnKeyMode == .hybrid)
        #expect(result.keyboardShortcutMode == .toggle)
        #expect(result.mouseButtonMode == .toggle)
        // Primary shortcut derived in memory without writing to UserDefaults.
        #expect(result.primaryHotkeySource == .mouseButton)
        #expect(defaults.object(forKey: SettingsStore.Keys.primaryHotkeySource) == nil)
    }

    @Test func absentPrimaryHotkeySourceIsNotPersistedAndRederivesUntilExplicitlyChosen() throws {
        let defaults = try makeDefaults()
        defaults.set(false, forKey: SettingsStore.Keys.fnKeyEnabled)

        let first = SettingsStore(defaults: defaults, hasCustomShortcut: { true }, connectedDevices: { [] })
        #expect(first.primaryHotkeySource == .keyboardShortcut)
        #expect(defaults.object(forKey: SettingsStore.Keys.primaryHotkeySource) == nil)

        // Without an explicit write, changing the setup still re-derives on the next launch.
        first.mouseButtonEnabled = true
        let second = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
        #expect(second.primaryHotkeySource == .mouseButton)
        #expect(defaults.object(forKey: SettingsStore.Keys.primaryHotkeySource) == nil)

        // Once explicitly chosen, it persists across launches regardless of live shortcut state.
        second.primaryHotkeySource = .keyboardShortcut
        #expect(defaults.string(forKey: SettingsStore.Keys.primaryHotkeySource) == HotkeySource.keyboardShortcut.rawValue)
        let third = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
        #expect(third.primaryHotkeySource == .keyboardShortcut)
    }

    @Test func invalidStoredValuesFallBackSafelyWithoutClobberingFutureKeys() throws {
        let defaults = try makeDefaults()
        defaults.set("futureEngine", forKey: SettingsStore.Keys.transcriptionEngine)
        defaults.set("bogusMode", forKey: SettingsStore.Keys.fnKeyMode)
        defaults.set(HotkeyMode.toggle.rawValue, forKey: SettingsStore.Keys.hotkeyMode)
        defaults.set("bogusLegacy", forKey: SettingsStore.Keys.keyboardShortcutMode)
        defaults.set("joystick", forKey: SettingsStore.Keys.primaryHotkeySource)
        defaults.set("unknownLevel", forKey: SettingsStore.Keys.uncertainWordsMode)
        defaults.set(
            [["uid": "", "name": "Empty"], ["uid": "usb-uid", "name": "USB"], ["uid": "usb-uid", "name": "Dup"]],
            forKey: SettingsStore.Keys.microphoneRanking
        )

        let store = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [usb] })

        #expect(store.transcriptionEngine == .parakeet)
        #expect(defaults.string(forKey: SettingsStore.Keys.transcriptionEngine) == "futureEngine")
        #expect(store.fnKeyMode == .toggle)
        #expect(store.keyboardShortcutMode == .toggle)
        #expect(store.primaryHotkeySource == .fnKey)
        #expect(defaults.string(forKey: SettingsStore.Keys.primaryHotkeySource) == "joystick")
        #expect(store.uncertainWordsMode == .off)
        #expect(store.microphoneRanking == [RankedMicrophone(uid: "usb-uid", name: "USB")])
    }

    @Test func invalidHotkeyModeWithInvalidLegacyDefaultsToPushToTalk() throws {
        let defaults = try makeDefaults()
        defaults.set("invalid", forKey: SettingsStore.Keys.hotkeyMode)
        defaults.set("alsoInvalid", forKey: SettingsStore.Keys.mouseButtonMode)

        let store = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })

        #expect(store.fnKeyMode == .pushToTalk)
        #expect(store.keyboardShortcutMode == .pushToTalk)
        #expect(store.mouseButtonMode == .pushToTalk)
    }

    @Test func secondInitFromAlreadyMigratedDefaultsIsIdempotent() throws {
        let defaults = try makeDefaults()
        defaults.set(false, forKey: SettingsStore.Keys.fnKeyEnabled)
        defaults.set(true, forKey: UncertainWordsMode.LegacyKeys.flag)
        defaults.set(true, forKey: MicrophoneRanking.LegacyKeys.preferBuiltIn)

        let first = SettingsStore(
            defaults: defaults,
            hasCustomShortcut: { true },
            connectedDevices: { [builtIn] }
        )
        #expect(first.transcriptionEngine == .parakeet)
        #expect(first.primaryHotkeySource == .keyboardShortcut)
        #expect(first.uncertainWordsMode == .flagAfterInserting)
        #expect(first.microphoneRanking == [RankedMicrophone(uid: "built-in-uid", name: "MacBook Pro Microphone"), .systemDefault])

        // Re-initializing after legacy keys were migrated keeps every migrated value intact.
        let second = SettingsStore(
            defaults: defaults,
            hasCustomShortcut: { true },
            connectedDevices: { [] }
        )
        #expect(second.transcriptionEngine == first.transcriptionEngine)
        #expect(second.showExperimentalEngines == first.showExperimentalEngines)
        #expect(second.primaryHotkeySource == first.primaryHotkeySource)
        #expect(second.uncertainWordsMode == first.uncertainWordsMode)
        #expect(second.microphoneRanking == first.microphoneRanking)
    }
}
