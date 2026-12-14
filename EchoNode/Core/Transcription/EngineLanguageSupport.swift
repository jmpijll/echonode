import FluidAudio
import Foundation
import Speech

/// Languages the active engine can use when offering to switch dictation languages.
nonisolated enum EngineLanguageSupport {
    /// Published language set of the Parakeet v3 checkpoint, including Ultra.
    /// FluidAudio.Language also has script filters for other languages.
    private static let parakeetLanguages: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it",
        "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk"
    ]

    static func codes(for engine: TranscriptionEngineKind) async -> Set<String> {
        let pickable = Set(DictationLanguage.selectable.compactMap(\.isoCode))
        switch engine {
        case .parakeet, .parakeetUltra:
            return pickable.intersection(parakeetLanguages)
        case .nemotronStreaming:
            return pickable.intersection(NemotronUnifiedLanguage.allCases.map(\.rawValue))
        case .whisper:
            return pickable
        case .appleSpeech:
            let locales = await DictationTranscriber.supportedLocales
            return pickable.intersection(locales.compactMap { $0.language.languageCode?.identifier })
        }
    }
}
