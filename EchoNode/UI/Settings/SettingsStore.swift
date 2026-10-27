import Foundation
import KeyboardShortcuts
import Observation

/// Observable wrapper around UserDefaults for simple app preferences.
///
/// Properties mirror their persisted value and write through on change.
/// The backing `UserDefaults` is injectable so tests use their own suite.
@MainActor @Observable final class SettingsStore {
    nonisolated enum Keys {
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        /// Legacy single global setting, replaced by the three per-source modes below.
        /// Kept read-only, for migrating an upgrading user's prior choice
        /// forward — never written to again.
        static let hotkeyMode = "hotkeyMode"
        static let fnKeyMode = "fnKeyMode"
        static let keyboardShortcutMode = "keyboardShortcutMode"
        static let mouseButtonMode = "mouseButtonMode"
        static let fnKeyEnabled = "fnKeyEnabled"
        static let transcriptionEngine = "transcriptionEngine"
        static let dictationLanguageCode = "dictationLanguageCode"
        static let languageSuggestionEnabled = "languageSuggestionEnabled"
        static let languageSuggestionDates = "languageSuggestionDates"
        static let parakeetModelReady = "parakeetModelReady"
        static let parakeetUltraModelReady = "parakeetUltraModelReady"
        static let whisperModelReady = "whisperModelReady"
        static let nemotronStreamingModelReady = "nemotronStreamingModelReady"
        static let appleSpeechModelReady = "appleSpeechModelReady"
        static let parakeetModelDirectoryPath = "parakeetModelDirectoryPath"
        static let parakeetUltraModelDirectoryPath = "parakeetUltraModelDirectoryPath"
        static let whisperModelDirectoryPath = "whisperModelDirectoryPath"
        static let nemotronStreamingModelDirectoryPath = "nemotronStreamingModelDirectoryPath"
        static let appleSpeechModelDirectoryPath = "appleSpeechModelDirectoryPath"
        static let cleanupIntensity = "cleanupIntensity"
        static let toneByCategory = "toneByCategory"
        static let scratchpadText = "scratchpadText"
        static let soundFeedbackEnabled = "soundFeedbackEnabled"
        static let muteSystemAudioWhileDictating = "muteSystemAudioWhileDictating"
        static let hudOffsetX = "hudOffsetX"
        static let hudOffsetY = "hudOffsetY"
        static let preferredInputDeviceUID = "preferredInputDeviceUID"
        static let preferBuiltInMicrophone = "preferBuiltInMicrophone"
        static let mouseButtonEnabled = "mouseButtonEnabled"
        static let primaryHotkeySource = "primaryHotkeySource"
        static let mouseButtonNumber = "mouseButtonNumber"
        static let whisperModeEnabled = "whisperModeEnabled"
        static let vocabularyBoostingEnabled = "vocabularyBoostingEnabled"
        static let uncertainWordsMode = "uncertainWordsMode"
        static let selectedSettingsPane = "selectedSettingsPane"
        static let voiceLockEnabled = "voiceLockEnabled"
        static let crossLanguageTranslationEnabled = "crossLanguageTranslationEnabled"
        static let crossLanguageTargetLanguageCode = "crossLanguageTargetLanguageCode"
        static let standingInstruction = "standingInstruction"
        static let showExperimentalEngines = "showExperimentalEngines"
        static let keepRecordings = "keepRecordings"
        static let learnWordsFromCorrections = "learnWordsFromCorrections"
    }

    /// `internal`, not `private` — `SettingsStore+ModelReadiness.swift` needs it too.
    let defaults: UserDefaults

    /// Set when the user finishes (or skips) onboarding; gates the
    /// first-launch presentation of the onboarding window.
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    /// Hold-to-talk/toggle/hybrid behavior of the Fn key (independent per
    /// source; see `hotkeyMode(for:)`).
    var fnKeyMode: HotkeyMode {
        didSet { defaults.set(fnKeyMode.rawValue, forKey: Keys.fnKeyMode) }
    }

    /// Same as `fnKeyMode`, for the custom keyboard shortcut.
    var keyboardShortcutMode: HotkeyMode {
        didSet { defaults.set(keyboardShortcutMode.rawValue, forKey: Keys.keyboardShortcutMode) }
    }

    /// Same as `fnKeyMode`, for the spare mouse button.
    var mouseButtonMode: HotkeyMode {
        didSet { defaults.set(mouseButtonMode.rawValue, forKey: Keys.mouseButtonMode) }
    }

    /// Which dictation shortcut Settings shows first; the other two sit
    /// behind "Add another shortcut…". Presentation only — every source keeps
    /// its own enabled state and works whichever one is primary.
    var primaryHotkeySource: HotkeySource {
        didSet { defaults.set(primaryHotkeySource.rawValue, forKey: Keys.primaryHotkeySource) }
    }

    /// Whether the Fn (Globe) key starts dictation (on by default, Wispr-style).
    var fnKeyEnabled: Bool {
        didSet { defaults.set(fnKeyEnabled, forKey: Keys.fnKeyEnabled) }
    }

    /// Which ASR backend transcribes dictation (ADR 0002: Parakeet v3 default).
    var transcriptionEngine: TranscriptionEngineKind {
        didSet { defaults.set(transcriptionEngine.rawValue, forKey: Keys.transcriptionEngine) }
    }

    /// Whether experimental engines (M47: Nemotron) appear in the engine
    /// pickers. Off by default; the picker still shows an experimental engine
    /// that's *currently selected* regardless, so a demotion never hides a
    /// user's active choice.
    var showExperimentalEngines: Bool {
        didSet { defaults.set(showExperimentalEngines, forKey: Keys.showExperimentalEngines) }
    }

    /// Engines to offer in the pickers (Settings → Speech Engine, onboarding,
    /// menu bar): every non-experimental engine, plus any experimental one
    /// that's revealed or currently selected (M47 — Nemotron is experimental).
    var selectableEngines: [TranscriptionEngineKind] {
        TranscriptionEngineKind.allCases.filter { kind in
            !kind.isExperimental || showExperimentalEngines || kind == transcriptionEngine
        }
    }

    /// `selectableEngines` split into "best quality" (transcribes after you
    /// finish) and "live text" (streams) groups, in that order. Both groups
    /// are always present; shared by every picker surface (Settings → Speech
    /// Engine, onboarding, menu bar) so grouping and order stay consistent.
    var groupedSelectableEngines: [(isLive: Bool, engines: [TranscriptionEngineKind])] {
        let live = selectableEngines.filter(\.isStreaming)
        let quality = selectableEngines.filter { !$0.isStreaming }
        return [(false, quality), (true, live)]
    }

    /// Manual language override; `.auto` lets the engine detect it.
    var dictationLanguage: DictationLanguage {
        didSet { defaults.set(dictationLanguage.isoCode, forKey: Keys.dictationLanguageCode) }
    }

    /// Whether the pill may offer to switch the dictation language when a
    /// dictation was clearly in another one. On by default; the pill's
    /// "Don't suggest" button turns it off, and Settings → Dictation turns it
    /// back on.
    var languageSuggestionEnabled: Bool {
        didSet { defaults.set(languageSuggestionEnabled, forKey: Keys.languageSuggestionEnabled) }
    }

    /// ISO code → when the pill last offered to switch to that language, as
    /// epoch seconds (a native property-list value). Read and written only by
    /// `SettingsStore+LanguageSuggestion`, which keeps the offer to one per
    /// language per day, across launches.
    var languageSuggestionDates: [String: Double] {
        didSet { defaults.set(languageSuggestionDates, forKey: Keys.languageSuggestionDates) }
    }

    /// How aggressively the Foundation Models AI polish rewrites the
    /// rule pipeline's output; `.off` skips AI polish entirely.
    var cleanupIntensity: CleanupIntensity {
        didSet { defaults.set(cleanupIntensity.rawValue, forKey: Keys.cleanupIntensity) }
    }

    /// `AppCategory.rawValue` → `ToneStyle.rawValue`; a plain `[String: String]`
    /// is natively property-list-compatible, so no JSON encoding is needed.
    private var toneByCategory: [String: String] {
        didSet { defaults.set(toneByCategory, forKey: Keys.toneByCategory) }
    }

    /// The scratchpad window's content, persisted as plain text —
    /// there's exactly one scratchpad, so UserDefaults is simpler than a
    /// SwiftData model for this single blob.
    var scratchpadText: String {
        didSet { defaults.set(scratchpadText, forKey: Keys.scratchpadText) }
    }

    /// Short chimes marking recording start/stop; on by default.
    var soundFeedbackEnabled: Bool {
        didSet { defaults.set(soundFeedbackEnabled, forKey: Keys.soundFeedbackEnabled) }
    }

    /// Temporarily mutes the system output device while recording;
    /// off by default — unlike sound feedback, this reaches outside the
    /// app's own boundary into system-wide audio state.
    var muteSystemAudioWhileDictating: Bool {
        didSet {
            defaults.set(muteSystemAudioWhileDictating, forKey: Keys.muteSystemAudioWhileDictating)
        }
    }

    /// How far the recording pill has been dragged from its default
    /// bottom-center position (screen points) — 0 until the user drags it.
    /// Stored as an *offset* from the default, not an absolute screen
    /// point, so `HUDPanelController` can re-derive a sane position even if
    /// the screen it was dragged on is no longer the active one (e.g. an
    /// external display gets disconnected).
    var hudOffsetX: Double {
        didSet { defaults.set(hudOffsetX, forKey: Keys.hudOffsetX) }
    }

    var hudOffsetY: Double {
        didSet { defaults.set(hudOffsetY, forKey: Keys.hudOffsetY) }
    }

    /// A specific input device's UID to force capture onto, or `nil` for
    /// whatever macOS considers the system default (the existing, unchanged
    /// behavior). Stored as a UID (stable across reconnects/reboots), not an
    /// `AudioDeviceID` (only stable for the current hardware session) — see
    /// `AudioInputDevice`'s doc comment.
    var preferredInputDeviceUID: String? {
        didSet { defaults.set(preferredInputDeviceUID, forKey: Keys.preferredInputDeviceUID) }
    }

    /// When on and no specific device is chosen above, actively selects the
    /// Mac's built-in microphone instead of whatever the system default
    /// happens to be: a Bluetooth headset as the default input silently
    /// drops macOS into low-bandwidth call-quality audio and transcription
    /// accuracy collapses with no hint why.
    var preferBuiltInMicrophone: Bool {
        didSet { defaults.set(preferBuiltInMicrophone, forKey: Keys.preferBuiltInMicrophone) }
    }

    /// Whether a spare mouse button also starts/stops dictation,
    /// alongside the Fn key and the KeyboardShortcuts combo. Off by default —
    /// unlike the Fn key, an accidental extra-button click during normal
    /// mouse use is a more plausible false trigger.
    var mouseButtonEnabled: Bool {
        didSet { defaults.set(mouseButtonEnabled, forKey: Keys.mouseButtonEnabled) }
    }

    /// The `NSEvent.buttonNumber` to watch for. 0/1/2 are
    /// left/right/middle, which stay reserved for their normal system
    /// meaning — only 3+ ("extra" side/back buttons) are offered. Defaults
    /// to 3, the most common first extra button on multi-button mice.
    var mouseButtonNumber: Int {
        didSet { defaults.set(mouseButtonNumber, forKey: Keys.mouseButtonNumber) }
    }

    /// Uses a far more permissive VAD speech-probability threshold
    /// (`SileroVoiceActivityDetector`'s dedicated whisper-sensitivity
    /// instance) so genuinely whispered speech, which never crosses the
    /// app's normal 0.85 threshold, is still detected as speech at all.
    /// "Whisper mode" is unrelated to `TranscriptionEngineKind.whisper` (the
    /// Whisper ASR engine); this setting affects VAD detection regardless of
    /// which transcription engine is selected. Off by default: left on
    /// permanently, the lower threshold would likely pick up more false
    /// positives (room tone, HVAC hum) during normal dictation.
    var whisperModeEnabled: Bool {
        didSet { defaults.set(whisperModeEnabled, forKey: Keys.whisperModeEnabled) }
    }

    /// When on, vocabulary terms (Settings → Text) are used to correct
    /// commonly-misheard names/jargon: acoustic CTC rescoring for
    /// Parakeet/Nemotron (a second ~97.5 MB model, downloaded on first
    /// enable) and contextual strings for Apple Speech (no extra download).
    /// Whisper ignores the terms. Off by default — a download and an extra
    /// inference pass for a feature most dictation doesn't need.
    var vocabularyBoostingEnabled: Bool {
        didSet { defaults.set(vocabularyBoostingEnabled, forKey: Keys.vocabularyBoostingEnabled) }
    }

    /// After a dictation, watch the one field it went into for about a minute
    /// and add names you correct there to the Vocabulary (`CorrectionLearner`).
    /// Off by default: it is the only feature that reads text back from another
    /// app's field after the dictation is done.
    var learnWordsFromCorrections: Bool {
        didSet { defaults.set(learnWordsFromCorrections, forKey: Keys.learnWordsFromCorrections) }
    }

    /// Keep each dictation's audio on this Mac for 7 days, for replay and
    /// "Transcribe Again With" (Library). Off by default. Turning it off is
    /// done through `HistoryStore.deleteAllRecordings` after a confirmation,
    /// not by flipping this alone.
    var keepRecordings: Bool {
        didSet { defaults.set(keepRecordings, forKey: Keys.keepRecordings) }
    }

    /// The Settings pane that was showing last, so the window reopens there.
    var selectedSettingsTab: SettingsTab {
        didSet { defaults.set(selectedSettingsTab.rawValue, forKey: Keys.selectedSettingsPane) }
    }

    /// What to do about words the Speech Engine was unsure of (Settings →
    /// General → Advanced). Off by default: Whisper and Apple Speech only
    /// compute per-word confidence when this is on (a small extra decode
    /// cost); Parakeet already computes it for vocabulary boosting, so this
    /// only gates whether it is stored and acted on. Nemotron reports no
    /// usable per-word signal, so no level ever triggers for it.
    var uncertainWordsMode: UncertainWordsMode {
        didSet { defaults.set(uncertainWordsMode.rawValue, forKey: Keys.uncertainWordsMode) }
    }

    /// "Only transcribe me": warn/review (not a hard block) on a
    /// voice mismatch (`VoiceEnrollmentStore`). No-op until enrolled.
    var voiceLockEnabled: Bool {
        didSet { defaults.set(voiceLockEnabled, forKey: Keys.voiceLockEnabled) }
    }

    /// "Speak one language, insert another": translates the
    /// cleaned-up (but not yet AI-polished) transcript to
    /// `crossLanguageTargetLanguage` via Apple's on-device Translation
    /// framework before AI polish runs. Off by default; a no-op whenever
    /// the dictation's own language already matches the target.
    var crossLanguageTranslationEnabled: Bool {
        didSet { defaults.set(crossLanguageTranslationEnabled, forKey: Keys.crossLanguageTranslationEnabled) }
    }

    /// The language cross-language translation always translates *into* —
    /// deliberately a single fixed target, not a per-source-language
    /// mapping: the use case ("speak Dutch, insert English") is one
    /// bilingual user with one habitual target, not a general N-to-N
    /// translation matrix. Restricted to `DictationLanguage
    /// .crossLanguageTargets` (the five languages the app has validated,
    /// not every language Translation itself supports) — never `.auto`,
    /// since a translation target has to be a concrete language.
    var crossLanguageTargetLanguage: DictationLanguage {
        didSet { defaults.set(crossLanguageTargetLanguage.isoCode, forKey: Keys.crossLanguageTargetLanguageCode) }
    }

    /// A persistent, user-authored style preference appended to every
    /// AI-polish call, e.g. "never use em dashes" or "always write numbers
    /// as digits". Empty by default. Global, not per-app-category, matching `cleanupIntensity`'s
    /// own scope rather than `toneByCategory`'s — this is a style rule the
    /// user wants everywhere, not one that varies by app. Subordinate to
    /// `PolishPromptBuilder`'s critical rules by construction (see that
    /// type's `Configuration` doc comment), so a careless or contradictory
    /// instruction can't override them.
    var standingInstruction: String {
        didSet { defaults.set(standingInstruction, forKey: Keys.standingInstruction) }
    }

    /// - Parameter hasCustomShortcut: whether a custom dictation shortcut is
    ///   recorded; only consulted to choose the primary shortcut the first
    ///   time, for a user who predates that choice.
    init(
        defaults: UserDefaults = .standard,
        hasCustomShortcut: () -> Bool = { KeyboardShortcuts.getShortcut(for: .dictation) != nil }
    ) {
        self.defaults = defaults
        // First, before any migration below writes or removes a key: a fresh
        // install must still look empty here, and a legacy key an old install
        // is recognised by must still be present.
        let resolvedEngine = EngineDefault.resolve(in: defaults)
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        // Hotkey mode is per-source; the legacy single global setting carries
        // forward to all three sources for an upgrading user rather than
        // silently resetting to the default.
        let legacyHotkeyMode = defaults.string(forKey: Keys.hotkeyMode).flatMap(HotkeyMode.init)
        fnKeyMode = defaults.string(forKey: Keys.fnKeyMode).flatMap(HotkeyMode.init) ?? legacyHotkeyMode ?? .pushToTalk
        keyboardShortcutMode = defaults.string(forKey: Keys.keyboardShortcutMode).flatMap(HotkeyMode.init)
            ?? legacyHotkeyMode ?? .pushToTalk
        mouseButtonMode = defaults.string(forKey: Keys.mouseButtonMode).flatMap(HotkeyMode.init)
            ?? legacyHotkeyMode ?? .pushToTalk
        fnKeyEnabled = defaults.object(forKey: Keys.fnKeyEnabled) as? Bool ?? true
        transcriptionEngine = resolvedEngine
        // Reveal experimental engines if the stored preference says so, or
        // (migration) if the user already has one selected — a demotion must
        // never make a user's active engine vanish from the picker.
        showExperimentalEngines = defaults.bool(forKey: Keys.showExperimentalEngines) || resolvedEngine.isExperimental
        dictationLanguage = DictationLanguage(isoCode: defaults.string(forKey: Keys.dictationLanguageCode))
        languageSuggestionEnabled = defaults.object(forKey: Keys.languageSuggestionEnabled) as? Bool ?? true
        languageSuggestionDates = defaults.dictionary(forKey: Keys.languageSuggestionDates) as? [String: Double] ?? [:]
        cleanupIntensity = defaults.string(forKey: Keys.cleanupIntensity).flatMap(CleanupIntensity.init) ?? .standard
        toneByCategory = defaults.dictionary(forKey: Keys.toneByCategory) as? [String: String] ?? [:]
        scratchpadText = defaults.string(forKey: Keys.scratchpadText) ?? ""
        soundFeedbackEnabled = defaults.object(forKey: Keys.soundFeedbackEnabled) as? Bool ?? true
        muteSystemAudioWhileDictating = defaults.bool(forKey: Keys.muteSystemAudioWhileDictating)
        hudOffsetX = defaults.double(forKey: Keys.hudOffsetX)
        hudOffsetY = defaults.double(forKey: Keys.hudOffsetY)
        preferredInputDeviceUID = defaults.string(forKey: Keys.preferredInputDeviceUID)
        preferBuiltInMicrophone = defaults.bool(forKey: Keys.preferBuiltInMicrophone)
        mouseButtonEnabled = defaults.bool(forKey: Keys.mouseButtonEnabled)
        mouseButtonNumber = defaults.object(forKey: Keys.mouseButtonNumber) as? Int ?? 3
        primaryHotkeySource = defaults.string(forKey: Keys.primaryHotkeySource).flatMap(HotkeySource.init(rawValue:))
            ?? HotkeySource.initialPrimary(
                fnEnabled: defaults.object(forKey: Keys.fnKeyEnabled) as? Bool ?? true,
                customShortcutSet: hasCustomShortcut(),
                mouseButtonEnabled: defaults.bool(forKey: Keys.mouseButtonEnabled)
            )
        whisperModeEnabled = defaults.bool(forKey: Keys.whisperModeEnabled)
        vocabularyBoostingEnabled = defaults.bool(forKey: Keys.vocabularyBoostingEnabled)
        selectedSettingsTab = defaults.string(forKey: Keys.selectedSettingsPane).flatMap(SettingsTab.init(rawValue:)) ?? .general
        UncertainWordsMode.migrateLegacyToggles(in: defaults, key: Keys.uncertainWordsMode)
        uncertainWordsMode = defaults.string(forKey: Keys.uncertainWordsMode).flatMap(UncertainWordsMode.init) ?? .off
        voiceLockEnabled = defaults.bool(forKey: Keys.voiceLockEnabled)
        crossLanguageTranslationEnabled = defaults.bool(forKey: Keys.crossLanguageTranslationEnabled)
        crossLanguageTargetLanguage = DictationLanguage(
            isoCode: defaults.string(forKey: Keys.crossLanguageTargetLanguageCode) ?? "en"
        )
        standingInstruction = defaults.string(forKey: Keys.standingInstruction) ?? ""
        keepRecordings = defaults.bool(forKey: Keys.keepRecordings)
        learnWordsFromCorrections = defaults.bool(forKey: Keys.learnWordsFromCorrections)
    }

    /// Which behavior a given hotkey source should use.
    func hotkeyMode(for source: HotkeySource) -> HotkeyMode {
        switch source {
        case .fnKey: fnKeyMode
        case .keyboardShortcut: keyboardShortcutMode
        case .mouseButton: mouseButtonMode
        }
    }

    func tone(for category: AppCategory) -> ToneStyle {
        if let saved = toneByCategory[category.rawValue].flatMap(ToneStyle.init) {
            return saved
        }
        // Code defaults to Literal, not Casual — every other tone
        // implies rewording, which corrupts dictated identifiers.
        return category == .code ? .literal : .casual
    }

    func setTone(_ tone: ToneStyle, for category: AppCategory) {
        toneByCategory[category.rawValue] = tone.rawValue
    }
}
