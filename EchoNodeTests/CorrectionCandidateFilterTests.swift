@testable import EchoNode
import Foundation
import Testing

/// A lexicon with a fixed idea of what is an ordinary word and what is a name.
struct FakeLexicon: WordLexicon {
    var knownWords: Set<String> = []
    var names: Set<String> = []

    func isKnownWord(_ word: String, languageCode _: String?) -> Bool {
        knownWords.contains(word.lowercased())
    }

    func isName(_ word: String, in _: String, languageCode _: String?) -> Bool {
        names.contains(word)
    }
}

struct CorrectionCandidateFilterTests {
    private let lexicon = FakeLexicon(
        knownWords: ["there", "their", "monday", "rechnung", "rekening", "john", "mary", "weather", "whether"],
        names: ["John", "Marie"]
    )

    private func replacement(_ old: [String], _ new: [String]) -> WordReplacement {
        WordReplacement(old: old, new: new, oldRange: NSRange(location: 0, length: 1))
    }

    private func learned(_ replacements: [WordReplacement], lexicon: FakeLexicon? = nil) -> [String] {
        CorrectionCandidateFilter(lexicon: lexicon ?? self.lexicon)
            .learnable(replacements, editedContext: "", languageCode: "en").map(\.word)
    }

    @Test func aNameTheTaggerRecognisesIsLearnedEvenIfTheDictionaryKnowsIt() {
        #expect(learned([replacement(["Jon"], ["John"])]) == ["John"])
    }

    @Test func anUnknownCapitalisedTermIsLearned() {
        #expect(learned([replacement(["cuba", "netties"], ["Kubernetes"])]) == ["Kubernetes"])
        #expect(learned([replacement(["in", "video"], ["NVIDIA"])]) == ["NVIDIA"])
        #expect(learned([replacement(["eye phone"], ["iPhone"])]) == ["iPhone"])
    }

    @Test func commonWordsAreNeverLearned() {
        #expect(learned([replacement(["their"], ["there"])]).isEmpty)
        #expect(learned([replacement(["monde"], ["Monday"])]).isEmpty, "known and not a name")
        #expect(learned([replacement(["weather"], ["whether"])]).isEmpty)
    }

    @Test func aCapitalisedGermanNounIsACommonWordNotAName() {
        #expect(learned([replacement(["Rekening"], ["Rechnung"])]).isEmpty)
    }

    @Test func aLowerCaseWordIsNeverLearned() {
        #expect(learned([replacement(["cube ctl"], ["kubectl"])]).isEmpty)
    }

    @Test func aCaseOnlyFixOfAnUnknownTermCounts() {
        #expect(learned([replacement(["nvidia"], ["NVIDIA"])]) == ["NVIDIA"])
    }

    @Test func aRewriteIsNotACorrection() {
        #expect(learned([replacement(["someone"], ["Sarah"])]).isEmpty)
        #expect(learned([replacement(["the", "report"], ["Kubernetes"])]).isEmpty)
    }

    @Test func wordsWithDigitsPunctuationOrTheWrongLengthAreSkipped() {
        #expect(learned([replacement(["gpt four"], ["GPT4"])]).isEmpty)
        #expect(learned([replacement(["ab"], ["Ab"])]).isEmpty)
        #expect(learned([replacement(["jon"], ["John!"])]).isEmpty)
        #expect(learned([replacement(["x"], [String(repeating: "Abc", count: 20)])]).isEmpty)
    }

    @Test func aManyForManyReplacementPairsWordsOneForOne() {
        #expect(learned([replacement(["jon", "smit"], ["John", "Smith"])]) == ["John", "Smith"])
    }

    @Test func aLongPhraseReplacedByOneWordIsNotACorrection() {
        #expect(learned([replacement(["a", "b", "c", "d"], ["Kubernetes"])]).isEmpty)
        #expect(learned([replacement(["a", "b"], ["Kubernetes", "Docker", "Helm"])]).isEmpty)
    }

    @Test func theSameWordTwiceIsLearnedOnce() {
        let twice = [replacement(["jon"], ["John"]), replacement(["jonn"], ["John"])]
        #expect(learned(twice).count == 1)
    }

    @Test func theLexiconIsAskedAboutTheCorrectedWordInItsLanguage() {
        struct Spy: WordLexicon {
            let seen: Box
            final class Box { var languages: [String?] = [] }
            func isKnownWord(_: String, languageCode: String?) -> Bool {
                seen.languages.append(languageCode)
                return false
            }

            func isName(_: String, in _: String, languageCode _: String?) -> Bool {
                false
            }
        }
        let box = Spy.Box()
        let filter = CorrectionCandidateFilter(lexicon: Spy(seen: box))
        _ = filter.learnable([replacement(["sjoert"], ["Sjoerd"])], editedContext: "Bel Sjoerd", languageCode: "nl")
        #expect(box.languages == ["nl"])
    }

    @Test func nameShapeRules() {
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("Sjoerd"))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("O’Brien"))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("Jean-Luc"))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("macOS"))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("Ünal"))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("monday"))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("-Jon"))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("Jon3"))
    }
}

/// The real lexicon against the system's own spell checker and name tagger,
/// with only answers that don't depend on the OS version or locale.
struct SystemWordLexiconTests {
    @Test func ordinaryEnglishWordsAreKnownAndNonsenseIsNot() {
        let lexicon = SystemWordLexicon()
        #expect(lexicon.isKnownWord("hello", languageCode: "en"))
        #expect(!lexicon.isKnownWord("Qzxvbnkw", languageCode: "en"))
    }

    @Test func aLanguageItCannotCheckCountsAsKnownSoNothingIsLearnedFromIt() {
        #expect(SystemWordLexicon().isKnownWord("Qzxvbnkw", languageCode: nil))
        #expect(SystemWordLexicon().isKnownWord("Qzxvbnkw", languageCode: "zz"))
    }

    @Test func anOrdinaryNounIsNotAName() {
        #expect(!SystemWordLexicon().isName("meeting", in: "Tell them about the meeting", languageCode: "en"))
    }
}
