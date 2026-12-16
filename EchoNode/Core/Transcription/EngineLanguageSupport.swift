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
        switch engine {
        case .parakeet, .parakeetUltra:
            pickable.intersection(parakeetLanguages)
        case .nemotronStreaming:
            pickable.intersection(NemotronUnifiedLanguage.allCases.map(\.rawValue))
        case .whisper:
            pickable
        case .appleSpeech:
            await appleSpeechCodes(from: DictationTranscriber.supportedLocales)
        }
    }

    /// The picker languages among Apple Speech's locales. Which locales macOS
    /// reports depends on the Mac, so tests pass their own.
    static func appleSpeechCodes(from locales: [Locale]) -> Set<String> {
        pickable.intersection(locales.compactMap { $0.language.languageCode?.identifier })
    }

    private static var pickable: Set<String> {
        Set(DictationLanguage.selectable.compactMap(\.isoCode))
    }
}
