import FluidAudio
import Foundation

/// A language the user can pick for transcription in Dictation settings,
/// independent of any specific ASR backend.
nonisolated struct DictationLanguage: Hashable, Identifiable, Sendable {
    /// ISO 639-1 code; `nil` means auto-detect (each engine's own default).
    let isoCode: String?

    var id: String {
        isoCode ?? "auto"
    }

    var displayName: String {
        guard let isoCode else { return "Auto-detect" }
        return Locale.current.localizedString(forLanguageCode: isoCode)?.capitalized(with: .current) ?? isoCode
    }

    static let auto = DictationLanguage(isoCode: nil)

    /// Parakeet v3's 25 supported languages (ADR 0002) — WhisperKit accepts
    /// the same ISO codes and supports many more; this list is the initial
    /// picker scope and can grow independently of the engines later.
    static let selectable: [DictationLanguage] = [.auto] + Language.allCases
        .map { DictationLanguage(isoCode: $0.rawValue) }
        .sorted { $0.displayName < $1.displayName }
}
