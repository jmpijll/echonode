import Foundation

/// What the pill shows for a language suggestion, and what its two buttons do.
/// A plain value so `AppState` (and `RecordingHUDView`) can hold it without
/// knowing about the offer's lifecycle.
struct LanguageSuggestionPrompt {
    let languageName: String
    let switchLanguage: () -> Void
    let disableSuggestions: () -> Void
}

/// Offers a one-click switch to the language a dictation was actually in.
///
/// Only the pill's presentation and the two actions live here; whether a
/// suggestion is worth making at all is `LanguageSuggestionPolicy`'s decision.
/// The offer records the day's suggestion the moment it appears, so ignoring
/// it still counts towards the one-per-language-per-day limit.
@MainActor final class LanguageSuggestionOffer {
    static let window: Duration = .seconds(6)

    private let appState: AppState
    private let settings: SettingsStore
    private let now: () -> Date
    private let timer: AutoStopTimer
    private let present: () -> Void
    private let dismissPill: () -> Void
    private let flash: (HUDFlash) -> Void
    private var pending: LanguageSuggestion?

    init(
        appState: AppState,
        settings: SettingsStore,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping () -> Date = Date.init,
        present: @escaping () -> Void,
        dismissPill: @escaping () -> Void,
        flash: @escaping (HUDFlash) -> Void
    ) {
        self.appState = appState
        self.settings = settings
        self.now = now
        timer = AutoStopTimer(clock: clock)
        self.present = present
        self.dismissPill = dismissPill
        self.flash = flash
        appState.observePhase { [weak self] _ in self?.withdraw() }
    }

    var isOffering: Bool {
        pending != nil
    }

    /// Shows the offer for `suggestion`, replacing one still up. Ignored unless
    /// the app is idle — the pill belongs to whatever is running otherwise.
    func offer(_ suggestion: LanguageSuggestion) {
        guard appState.phase == .idle, settings.languageSuggestionEnabled,
              let selected = settings.dictationLanguage.isoCode,
              let isoCode = suggestion.language.isoCode, selected != isoCode else { return }
        clear()
        pending = suggestion
        settings.recordLanguageSuggestion(for: isoCode, at: now())
        appState.languageSuggestion = LanguageSuggestionPrompt(
            languageName: suggestion.language.displayName,
            switchLanguage: { [weak self] in self?.switchLanguage(to: suggestion) },
            disableSuggestions: { [weak self] in self?.disableSuggestions(for: suggestion) }
        )
        present()
        timer.schedule(after: Self.window) { [weak self] in self?.expire() }
    }

    /// Withdraws the offer without touching the panel, for anything that takes
    /// it over or hides it: a recording, Command Mode, a flash or the HUD
    /// hiding.
    func withdraw() {
        clear()
    }

    /// Sets the language for every future dictation, not just the next one —
    /// the user selected a specific language on purpose, so the fix is that
    /// language rather than Auto-detect.
    private func switchLanguage(to suggestion: LanguageSuggestion) {
        guard pending == suggestion else { return }
        clear()
        settings.dictationLanguage = suggestion.language
        flash(.languageSwitched(suggestion.language.displayName))
    }

    private func disableSuggestions(for suggestion: LanguageSuggestion) {
        guard pending == suggestion else { return }
        clear()
        settings.languageSuggestionEnabled = false
        flash(.languageSuggestionsOff)
    }

    private func expire() {
        guard pending != nil else { return }
        clear()
        if appState.phase == .idle {
            dismissPill()
        }
    }

    private func clear() {
        timer.cancel()
        pending = nil
        appState.languageSuggestion = nil
    }
}
