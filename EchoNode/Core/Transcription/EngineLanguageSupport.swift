import Foundation
import Speech

/// Which of the app's pickable dictation languages a Speech Engine can
/// actually transcribe. A switch suggestion is only useful if the next
/// dictation can use the language it switches to.
nonisolated enum EngineLanguageSupport {
    /// `DictationLanguage.selectable`'s codes narrowed to `engine`'s own
    /// support. Parakeet's 25 languages *are* the picker's scope, and Whisper
    /// (99+) and Nemotron (100+) cover all of it, so only Apple Speech needs
    /// asking.
    static func codes(for engine: TranscriptionEngineKind) async -> Set<String> {
        let pickable = Set(DictationLanguage.selectable.compactMap(\.isoCode))
        guard engine == .appleSpeech else { return pickable }
        // Apple Speech supports 33 locales on macOS 26, and seven of the
        // picker's 25 are not among them (Estonian, Latvian, Lithuanian,
        // Maltese, Slovenian, Bosnian, Belarusian) — so this cannot assume the
        // picker's scope the way the other engines can.
        let supported = await DictationTranscriber.supportedLocales.compactMap { $0.language.languageCode?.identifier }
        return pickable.intersection(supported)
    }
}
