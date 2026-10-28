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

    @Test func spokenLanguagesPreserveLegacyDefaultAndPersistSelections() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: SettingsStore.Keys.hasCompletedOnboarding)
        let store = SettingsStore(defaults: defaults)
        #expect(store.spokenLanguageCodes == nil)
        #expect(store.hasCompletedOnboarding)
        store.spokenLanguageCodes = ["nl", "en"]
        #expect(SettingsStore(defaults: defaults).spokenLanguageCodes == ["nl", "en"])
        store.spokenLanguageCodes = []
        #expect(SettingsStore(defaults: defaults).spokenLanguageCodes == [])
    }

    @Test func writesUseTheExpectedKey() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)

        store.hasCompletedOnboarding = true

        #expect(defaults.bool(forKey: SettingsStore.Keys.hasCompletedOnboarding))
    }

    // MARK: - M47 engine-merge migration (M47-0)

    /// A user who had selected the retired `appleSpeechStreaming` engine lands
    /// on the merged `appleSpeech` after upgrade — never silently on Parakeet.
    @Test func retiredAppleStreamingSelectionMigratesToAppleSpeech() {
        let defaults = makeDefaults()
        defaults.set("appleSpeechStreaming", forKey: SettingsStore.Keys.transcriptionEngine)

        let store = SettingsStore(defaults: defaults)

        #expect(store.transcriptionEngine == .appleSpeech)
    }

    /// A user on the now-experimental Nemotron keeps it selected *and* has it
    /// revealed in the picker — a demotion must not hide an active choice.
    @Test func existingExperimentalEngineSelectionStaysVisible() {
        let defaults = makeDefaults()
        defaults.set(TranscriptionEngineKind.nemotronStreaming.rawValue, forKey: SettingsStore.Keys.transcriptionEngine)

        let store = SettingsStore(defaults: defaults)

        #expect(store.transcriptionEngine == .nemotronStreaming)
        #expect(store.showExperimentalEngines)
        #expect(store.selectableEngines.contains(.nemotronStreaming))
    }

    /// A fresh install hides experimental engines from the picker by default.
    @Test func experimentalEnginesHiddenByDefault() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.showExperimentalEngines)
        #expect(!store.selectableEngines.contains(.nemotronStreaming))
        #expect(store.selectableEngines.contains(.appleSpeech))
    }

    // MARK: - Engine grouping

    /// Streaming is never a requirement for an engine to be pickable —
    /// `groupedSelectableEngines` is a soft filter: both groups always
    /// contain every matching engine, best quality first.
    @Test func groupedEnginesNeverHidesEitherGroup() throws {
        let store = SettingsStore(defaults: makeDefaults())
        store.showExperimentalEngines = true // reveal Nemotron too, for a full check

        let groups = store.groupedSelectableEngines
        #expect(groups.map(\.isLive) == [false, true])
        let live = try #require(groups.first { $0.isLive }).engines
        let quality = try #require(groups.first { !$0.isLive }).engines
        #expect(Set(live).isSubset(of: Set(TranscriptionEngineKind.allCases.filter(\.isStreaming))))
        #expect(Set(quality) == Set(store.selectableEngines.filter { !$0.isStreaming }))
        #expect(Set(live).union(quality) == Set(store.selectableEngines))
    }

    @Test func hotkeyDefaultsAreHoldToTalkWithFnEnabled() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.fnKeyMode == .pushToTalk)
        #expect(store.keyboardShortcutMode == .pushToTalk)
        #expect(store.mouseButtonMode == .pushToTalk)
        #expect(store.fnKeyEnabled)
    }

    @Test func hotkeyModePersistsPerSource() {
        let defaults = makeDefaults()

        let store = SettingsStore(defaults: defaults)
        store.fnKeyMode = .toggle
        store.keyboardShortcutMode = .hybrid
        // mouseButtonMode deliberately left at its default, to confirm the
        // three sources persist independently rather than sharing one value.

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.fnKeyMode == .toggle)
        #expect(reloaded.keyboardShortcutMode == .hybrid)
        #expect(reloaded.mouseButtonMode == .pushToTalk)
    }

    @Test func hotkeyModeUsesSourceHelper() {
        let store = SettingsStore(defaults: makeDefaults())
        store.mouseButtonMode = .hybrid

        #expect(store.hotkeyMode(for: .fnKey) == .pushToTalk)
        #expect(store.hotkeyMode(for: .mouseButton) == .hybrid)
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
        defaults.set("hyperdrive", forKey: SettingsStore.Keys.fnKeyMode)

        let store = SettingsStore(defaults: defaults)
        #expect(store.fnKeyMode == .pushToTalk)
    }

    // MARK: - M32 migration: legacy single `hotkeyMode` → per-source

    @Test func legacyGlobalHotkeyModeMigratesToAllThreeSources() {
        let defaults = makeDefaults()
        // Simulates a pre-M32 install where only the single global key was
        // ever written.
        defaults.set(HotkeyMode.toggle.rawValue, forKey: SettingsStore.Keys.hotkeyMode)

        let store = SettingsStore(defaults: defaults)
        #expect(store.fnKeyMode == .toggle)
        #expect(store.keyboardShortcutMode == .toggle)
        #expect(store.mouseButtonMode == .toggle)
    }

    @Test func perSourceValueTakesPriorityOverLegacyGlobal() {
        let defaults = makeDefaults()
        defaults.set(HotkeyMode.toggle.rawValue, forKey: SettingsStore.Keys.hotkeyMode)
        defaults.set(HotkeyMode.hybrid.rawValue, forKey: SettingsStore.Keys.fnKeyMode)

        let store = SettingsStore(defaults: defaults)
        #expect(store.fnKeyMode == .hybrid)
        // Sources with no per-source value yet still fall back to the legacy one.
        #expect(store.keyboardShortcutMode == .toggle)
    }

    @Test func noLegacyOrPerSourceValueDefaultsToHoldToTalk() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.fnKeyMode == .pushToTalk)
        #expect(store.keyboardShortcutMode == .pushToTalk)
        #expect(store.mouseButtonMode == .pushToTalk)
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

    @Test func aFreshInstallRanksOnlyTheSystemDefault() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.microphoneRanking == [.systemDefault])
    }

    @Test func theMicrophoneRankingPersistsInOrder() {
        let defaults = makeDefaults()
        let ranking = [
            RankedMicrophone(uid: "usb", name: "Studio USB"),
            RankedMicrophone(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
            .systemDefault
        ]

        SettingsStore(defaults: defaults).microphoneRanking = ranking

        #expect(SettingsStore(defaults: defaults).microphoneRanking == ranking)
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

    @Test func learningWordsFromCorrectionsIsOffByDefaultAndPersists() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        #expect(!store.learnWordsFromCorrections)

        store.learnWordsFromCorrections = true

        #expect(SettingsStore(defaults: defaults).learnWordsFromCorrections)
    }

    // MARK: - Last-open Settings pane

    @Test func settingsPaneDefaultsToGeneralAndIsRestoredOnRelaunch() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        #expect(store.selectedSettingsTab == .general)

        store.selectedSettingsTab = .apps
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }).selectedSettingsTab == .apps)
    }

    @Test func aRetiredSettingsPaneNameFallsBackToGeneral() {
        let defaults = makeDefaults()
        defaults.set("experimental", forKey: SettingsStore.Keys.selectedSettingsPane)
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }).selectedSettingsTab == .general)
    }

    @Test func theSavedTextPaneFromBeforeTheSplitOpensCleanup() {
        let defaults = makeDefaults()
        defaults.set("text", forKey: SettingsStore.Keys.selectedSettingsPane)
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }).selectedSettingsTab == .cleanup)
    }

    @Test func everyPaneIsRestoredByItsOwnSavedName() {
        for tab in SettingsTab.allCases {
            #expect(SettingsTab(savedValue: tab.rawValue) == tab)
        }
        #expect(SettingsTab(savedValue: "shortcuts") == nil)
    }

    // MARK: - Primary dictation shortcut

    @Test func primaryHotkeySourceIsChosenOnceFromTheExistingSetupThenPersists() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: SettingsStore.Keys.fnKeyEnabled)
        defaults.set(true, forKey: SettingsStore.Keys.mouseButtonEnabled)

        let store = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        #expect(store.primaryHotkeySource == .mouseButton)

        store.primaryHotkeySource = .keyboardShortcut
        // A later launch keeps the explicit choice, whatever the setup looks like.
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }).primaryHotkeySource == .keyboardShortcut)
    }

    @Test func primaryHotkeySourceDefaultsToFn() {
        #expect(SettingsStore(defaults: makeDefaults(), hasCustomShortcut: { false }).primaryHotkeySource == .fnKey)
    }

    // MARK: - Uncertain words

    @Test func uncertainWordsModeDefaultsToOffAndTracksNothing() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(store.uncertainWordsMode == .off)
        #expect(!store.uncertainWordsMode.tracksWordConfidence)
    }

    @Test func uncertainWordsModePersistsAndEveryActiveLevelTracksConfidence() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        for mode in UncertainWordsMode.allCases where mode != .off {
            store.uncertainWordsMode = mode
            #expect(SettingsStore(defaults: defaults).uncertainWordsMode == mode)
            #expect(mode.tracksWordConfidence)
        }
    }

    // MARK: - M54 cross-language translation

    @Test func crossLanguageTranslationDefaultsToOffWithEnglishTarget() {
        let store = SettingsStore(defaults: makeDefaults())
        #expect(!store.crossLanguageTranslationEnabled)
        #expect(store.crossLanguageTargetLanguage.isoCode == "en")
    }

    @Test func crossLanguageSettingsPersist() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)

        store.crossLanguageTranslationEnabled = true
        store.crossLanguageTargetLanguage = DictationLanguage(isoCode: "nl")

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.crossLanguageTranslationEnabled)
        #expect(reloaded.crossLanguageTargetLanguage.isoCode == "nl")
    }
}
