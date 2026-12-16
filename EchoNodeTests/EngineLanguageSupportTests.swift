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

    /// Apple covers fewer locales than the picker offers, and regional
    /// variants share one language code.
    @Test func appleSpeechOffersOnlyPickerLanguagesItLists() {
        let locales = ["en_US", "en_GB", "nl_NL", "qaa"].map(Locale.init(identifier:))
        #expect(EngineLanguageSupport.appleSpeechCodes(from: locales) == ["en", "nl"])
        #expect(EngineLanguageSupport.appleSpeechCodes(from: []).isEmpty)
    }

    /// The live list depends on the Mac (a CI runner reports fewer locales
    /// than a configured Mac), so only the guarantee that holds everywhere is
    /// checked here.
    @Test func appleSpeechNeverOffersALanguageThePickerDoesNotShow() async {
        let codes = await EngineLanguageSupport.codes(for: .appleSpeech)
        #expect(codes.isSubset(of: picker))
    }
}
