@testable import EchoNode
import Foundation
import Testing

/// A switch offer is only useful if the *next* dictation can use the language
/// it switches to, so these ask the real engines (and, for Apple Speech, the
/// real `DictationTranscriber`) instead of trusting the picker's scope.
struct EngineLanguageSupportTests {
    /// `DictationLanguage.selectable` without Auto-detect.
    private let picker = Set(DictationLanguage.selectable.compactMap(\.isoCode))

    @Test func whisperCoversThePicker() async {
        #expect(await EngineLanguageSupport.codes(for: .whisper) == picker)
    }

    @Test(arguments: [TranscriptionEngineKind.parakeet, .parakeetUltra, .nemotronStreaming])
    func checkpointLanguagesExcludeScriptFiltersWithoutAModelLanguage(engine: TranscriptionEngineKind) async {
        let codes = await EngineLanguageSupport.codes(for: engine)
        #expect(codes.count == 25)
        #expect(codes.isSubset(of: picker))
        #expect(codes.isDisjoint(with: ["bs", "be", "sr"]))
        #expect(codes.isSuperset(of: ["en", "nl", "de", "fr", "es"]))
    }

    @Test func appleSpeechIsNarrowedToWhatDictationTranscriberSupports() async {
        let codes = await EngineLanguageSupport.codes(for: .appleSpeech)
        #expect(!codes.isEmpty)
        #expect(codes.isSubset(of: picker), "never offer a language the picker does not show")
        // Every language the app's cleanup and translation are tested for is
        // on macOS 26's list.
        #expect(codes.isSuperset(of: ["en", "nl", "de", "fr", "es"]))
    }

    /// The reason this type exists: Apple covers fewer locales than the picker
    /// offers. If a
    /// future macOS closes the gap, this fails so the comment gets updated
    /// rather than quietly going stale.
    @Test func appleSpeechLeavesOutLanguagesItCannotTranscribe() async {
        let codes = await EngineLanguageSupport.codes(for: .appleSpeech)
        #expect(!codes.isSuperset(of: ["et", "lv", "lt", "mt", "sl", "bs", "be"]))
    }
}
