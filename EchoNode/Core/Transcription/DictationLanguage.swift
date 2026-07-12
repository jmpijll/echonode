import FluidAudio
import Foundation

/// A language the user can pick for transcription in Dictation settings,
/// independent of any specific ASR backend.
nonisolated struct DictationLanguage: Hashable, Identifiable {
    /// ISO 639-1 code; `nil` means auto-detect (each engine's own default).
    let isoCode: String?

    var id: String {
        isoCode ?? "auto"
    }

    /// Shown in the language picker — already locale-aware via `Locale.current`
    /// regardless of the app's own UI language, so e.g. a Dutch system shows
    /// "Engels" for English without needing an app String Catalog entry.
    var displayName: String {
        guard let isoCode else { return String(localized: "Auto-detect") }
        return Locale.current.localizedString(forLanguageCode: isoCode)?.capitalized(with: .current) ?? isoCode
    }

    /// Locale-invariant English name — used only by
    /// `PolishPromptBuilder.languageHint`, never for display. The AI polish
    /// instructions were tuned and live-verified against English language
    /// names ("Dutch", "English"); if the hint used `displayName` directly,
    /// a Dutch system locale would translate it to "Nederlands"/"Engels" and
    /// that reliability has never been tested.
    var englishName: String {
        guard let isoCode else { return "the detected language" }
        let english = Locale(identifier: "en")
        return english.localizedString(forLanguageCode: isoCode)?.capitalized(with: english) ?? isoCode
    }

    static let auto = DictationLanguage(isoCode: nil)

    /// Parakeet v3's 25 supported languages (ADR 0002) — WhisperKit accepts
    /// the same ISO codes and supports many more; this list is the initial
    /// picker scope and can grow independently of the engines later.
    static let selectable: [DictationLanguage] = [.auto] + Language.allCases
        .map { DictationLanguage(isoCode: $0.rawValue) }
        .sorted { $0.displayName < $1.displayName }
}
