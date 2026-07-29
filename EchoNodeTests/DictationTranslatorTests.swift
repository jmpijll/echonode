@testable import EchoNode
import Testing

/// M54: only the no-op short-circuits are safely unit-testable — a real
/// translate call needs the live Translation framework (a downloaded
/// language pack, an on-device model), the same "no unit tests for real
/// system state" precedent every other framework-backed engine in this
/// codebase already follows (`VoiceLockModel`, `VocabularyBoostingModel`,
/// the ASR engines themselves). What's tested here matters precisely
/// because it's the difference between "did nothing" and "made a real,
/// possibly slow, possibly failing framework call" for the overwhelmingly
/// common case (dictating in the language you already translate into).
@MainActor
struct DictationTranslatorTests {
    @Test func sameSourceAndTargetIsANoOp() async {
        let translator = DictationTranslator()
        let result = await translator.translate("hello world", from: "en", to: "en")
        #expect(result == "hello world")
    }

    @Test func emptyTextIsANoOpEvenForADifferentPair() async {
        let translator = DictationTranslator()
        let result = await translator.translate("", from: "nl", to: "en")
        #expect(result.isEmpty)
    }
}
