@testable import EchoNode
import Foundation
import Testing

@MainActor
struct SettingsStoreTests {
    /// A throwaway UserDefaults suite so tests never touch real preferences.
    private func makeDefaults() -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test func onboardingDefaultsToNotCompleted() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.hasCompletedOnboarding)
    }

    @Test func onboardingCompletionPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.hasCompletedOnboarding = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.hasCompletedOnboarding)
    }

    @Test func writesUseTheExpectedKey() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)

        store.hasCompletedOnboarding = true

        #expect(defaults.bool(forKey: SettingsStore.Keys.hasCompletedOnboarding))
    }

    @Test func hotkeyDefaultsAreHoldToTalkWithFnEnabled() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.hotkeyMode == .pushToTalk)
        #expect(store.fnKeyEnabled)
    }

    @Test func hotkeyModePersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.hotkeyMode = .toggle

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.hotkeyMode == .toggle)
    }

    @Test func fnKeyDisablingPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.fnKeyEnabled = false

        let reloaded = SettingsStore(defaults: defaults)
        #expect(!reloaded.fnKeyEnabled)
    }

    @Test func unknownHotkeyModeFallsBackToHoldToTalk() {
        let defaults = makeDefaults()
        defaults.set("hyperdrive", forKey: SettingsStore.Keys.hotkeyMode)

        let store = SettingsStore(defaults: defaults)
        #expect(store.hotkeyMode == .pushToTalk)
    }

    @Test func scratchpadTextDefaultsToEmpty() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.scratchpadText.isEmpty)
    }

    @Test func scratchpadTextPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.scratchpadText = "call mom at 5"

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.scratchpadText == "call mom at 5")
    }

    @Test func standingInstructionDefaultsToEmpty() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.standingInstruction.isEmpty)
    }

    @Test func standingInstructionPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.standingInstruction = "never use em dashes"

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.standingInstruction == "never use em dashes")
    }

    @Test func soundFeedbackDefaultsToEnabled() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.soundFeedbackEnabled)
    }

    @Test func soundFeedbackDisablingPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.soundFeedbackEnabled = false

        let reloaded = SettingsStore(defaults: defaults)
        #expect(!reloaded.soundFeedbackEnabled)
    }

    @Test func muteSystemAudioDefaultsToDisabled() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.muteSystemAudioWhileDictating)
    }

    @Test func muteSystemAudioEnablingPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.muteSystemAudioWhileDictating = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.muteSystemAudioWhileDictating)
    }

    @Test func microphonePreferencesDefaultToSystemDefault() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.preferredInputDeviceUID == nil)
        #expect(!store.preferBuiltInMicrophone)
    }

    @Test func preferredInputDeviceUIDPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.preferredInputDeviceUID = "BuiltInMicrophoneDevice"

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.preferredInputDeviceUID == "BuiltInMicrophoneDevice")
    }

    @Test func preferBuiltInMicrophoneEnablingPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.preferBuiltInMicrophone = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.preferBuiltInMicrophone)
    }

    @Test func mouseButtonDefaultsToDisabledWithButtonThree() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.mouseButtonEnabled)
        #expect(store.mouseButtonNumber == 3)
    }

    @Test func mouseButtonSettingsPersist() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.mouseButtonEnabled = true
        store.mouseButtonNumber = 5

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.mouseButtonEnabled)
        #expect(reloaded.mouseButtonNumber == 5)
    }

    @Test func whisperModeDefaultsToDisabled() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.whisperModeEnabled)
    }

    @Test func whisperModeSettingPersists() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.whisperModeEnabled = true

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.whisperModeEnabled)
    }
}
