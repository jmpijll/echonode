import Foundation

nonisolated extension SettingsStore.Keys {
    /// Every key declared in `SettingsStore.Keys`. `EngineDefault` reads any of them
    /// being present as proof the app was used before, so a new key must be added
    /// here; a test checks that this list covers every `static let` in the enum.
    static let all = [
        hasCompletedOnboarding,
        onboardingPointerPending,
        hotkeyMode,
        fnKeyMode,
        keyboardShortcutMode,
        mouseButtonMode,
        fnKeyEnabled,
        transcriptionEngine,
        dictationLanguageCode,
        languageSuggestionEnabled,
        spokenLanguageCodes,
        languageSuggestionDates,
        parakeetModelReady,
        parakeetUltraModelReady,
        whisperModelReady,
        nemotronStreamingModelReady,
        appleSpeechModelReady,
        parakeetModelDirectoryPath,
        parakeetUltraModelDirectoryPath,
        whisperModelDirectoryPath,
        nemotronStreamingModelDirectoryPath,
        appleSpeechModelDirectoryPath,
        cleanupIntensity,
        keepPolishReady,
        toneByCategory,
        scratchpadText,
        soundFeedbackEnabled,
        muteSystemAudioWhileDictating,
        hudOffsetX,
        hudOffsetY,
        microphoneRanking,
        mouseButtonEnabled,
        primaryHotkeySource,
        mouseButtonNumber,
        whisperModeEnabled,
        vocabularyBoostingEnabled,
        uncertainWordsMode,
        selectedSettingsPane,
        voiceLockEnabled,
        crossLanguageTranslationEnabled,
        crossLanguageTargetLanguageCode,
        standingInstruction,
        showExperimentalEngines,
        keepRecordings,
        learnWordsFromCorrections
    ]
}
