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

    final class Asked {
        var occurrences: [String] = []
    }

    var asked = Asked()

    func isName(_ word: String, at range: NSRange, in context: String, languageCode _: String?) -> Bool {
        if range.location != NSNotFound {
            asked.occurrences.append((context as NSString).substring(with: range))
        }
        return names.contains(word)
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
            .learnable(replacements, edited: EditedText(text: "", newWordRanges: []), languageCode: "en").map(\.word)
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

            func isName(_: String, at _: NSRange, in _: String, languageCode _: String?) -> Bool {
                false
            }
        }
        let box = Spy.Box()
        let filter = CorrectionCandidateFilter(lexicon: Spy(seen: box))
        _ = filter.learnable(
            [replacement(["sjoert"], ["Sjoerd"])], edited: EditedText(text: "Bel Sjoerd", newWordRanges: []), languageCode: "nl"
        )
        #expect(box.languages == ["nl"])
    }

    @Test func theLexiconIsAskedAboutTheCorrectedWordsOwnOccurrence() {
        let lexicon = FakeLexicon(knownWords: ["john", "marie"], names: ["John", "Marie"])
        let before = "Ask jon and marie about it. John knows."
        let after = "Ask John and Marie about it. John knows."
        let span = NSRange(location: 0, length: before.utf16.count)
        let found = CorrectionExtractor.replacements(before: before, after: after, span: span)
        let edited = CorrectionExtractor.editedText(inserted: before, span: span, replacements: found)

        let learned = CorrectionCandidateFilter(lexicon: lexicon).learnable(found, edited: edited, languageCode: "en")

        #expect(learned.map(\.word) == ["John", "Marie"])
        #expect(lexicon.asked.occurrences == ["John", "Marie"])
        #expect(edited.text == "Ask John and Marie about it. John knows.")
        #expect(edited.newWordRanges == [[NSRange(location: 4, length: 4)], [NSRange(location: 13, length: 5)]])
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

    /// macOS field text is not guaranteed to be NFC: a decomposed "René" ends
    /// in a combining accent scalar, which is not a letter, so the old
    /// last-scalar check rejected names that the composed spelling accepted.
    @Test func decomposedNamesAreAcceptedJustLikeComposedOnes() {
        let composed = "René"
        let decomposed = "Rene\u{0301}"
        #expect(composed == decomposed.precomposedStringWithCanonicalMapping)
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm(decomposed))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm("Jose\u{0301}"))
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm(decomposed.uppercased()))
    }

    @Test func decomposedNamesStillNeedTheSameShapeRules() {
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("rene\u{0301}"))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("Jo\u{0301}"))
    }

    /// The 3...32 bound counts graphemes, so a 32-grapheme decomposed name is
    /// at the boundary while 33 is rejected. "N\u{0308}" has no precomposed
    /// NFC code point, so it stays two scalars per grapheme and would trip any
    /// regression back to scalar counting (32 graphemes would read as 64).
    @Test func theLengthBoundaryCountsGraphemesNotScalars() {
        let decomposed = String(repeating: "N\u{0308}", count: 32)
        #expect(decomposed.precomposedStringWithCanonicalMapping.unicodeScalars.count == 64)
        #expect(CorrectionCandidateFilter.looksLikeNameOrTerm(decomposed))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm(String(repeating: "N\u{0308}", count: 33)))
    }

    /// `CharacterSet.letters` matches combining marks on Darwin, so a single
    /// letter wrapped in enclosing marks looked like three scalars of letters.
    @Test func enclosingCombiningMarksCannotFakeALongerName() {
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("A\u{20DD}\u{20DD}"))
    }

    @Test func markOnlyTextIsNeverAName() {
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("\u{0301}\u{0301}\u{0301}"))
        #expect(!CorrectionCandidateFilter.looksLikeNameOrTerm("A\u{0301}\u{0301}"))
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

    /// A bare prefix must not stand in for a real language: "e" used to pick
    /// the first available language starting with "e" ("en_GB"/"en") and
    /// report its misspellings as unknown words.
    @Test func aBarePrefixDoesNotSubstituteForALanguageCode() {
        #expect(SystemWordLexicon().isKnownWord("Qzxvbnkw", languageCode: "e"))
    }

    @Test func theLanguageResolverPrefersAnExactCodeOverALocaleVariant() {
        let languages = ["en_GB", "en", "en_US", "nl_NL"]
        #expect(SystemWordLexicon.availableLanguage(for: "en", among: languages) == "en")
        #expect(SystemWordLexicon.availableLanguage(for: "en_GB", among: languages) == "en_GB")
        #expect(SystemWordLexicon.availableLanguage(for: "en_US", among: languages) == "en_US")
        #expect(SystemWordLexicon.availableLanguage(for: "nl", among: languages) == "nl_NL")
    }

    @Test func theLanguageResolverRejectsBarePrefixesAndUnknownCodes() {
        let languages = ["en_GB", "en", "en_US", "nl_NL"]
        #expect(SystemWordLexicon.availableLanguage(for: "e", among: languages) == nil)
        #expect(SystemWordLexicon.availableLanguage(for: "fr", among: languages) == nil)
        #expect(SystemWordLexicon.availableLanguage(for: "nl_N", among: languages) == nil)
    }

    @Test func anOrdinaryNounIsNotAName() {
        let context = "Tell them about the meeting"
        let range = (context as NSString).range(of: "meeting")
        #expect(!SystemWordLexicon().isName("meeting", at: range, in: context, languageCode: "en"))
    }

    @Test func aRangeThatIsNotTheWordIsNeverAName() {
        let context = "The Man called Manchester yesterday"
        let lexicon = SystemWordLexicon()
        #expect(!lexicon.isName("Man", at: NSRange(location: NSNotFound, length: 0), in: context, languageCode: "en"))
        #expect(!lexicon.isName("Man", at: NSRange(location: 4, length: 99), in: context, languageCode: "en"))
        #expect(
            !lexicon.isName("Manchester", at: NSRange(location: 4, length: 3), in: context, languageCode: "en"),
            "range holds Man, not the word"
        )
        #expect(!lexicon.isName("Man", at: NSRange(location: -1, length: 3), in: context, languageCode: "en"))
    }

    /// A word inside a longer tagged name is not itself a name: "Man" sits in
    /// "Manchester". Run through the whole pipeline with the real lexicon.
    @Test func aCommonWordInsideATaggedNameIsNotLearned() {
        let before = "The man called Manchester yesterday"
        let after = "The Man called Manchester yesterday"
        let span = NSRange(location: 0, length: before.utf16.count)
        let found = CorrectionExtractor.replacements(before: before, after: after, span: span)
        let edited = CorrectionExtractor.editedText(inserted: before, span: span, replacements: found)

        let learned = CorrectionCandidateFilter(lexicon: SystemWordLexicon()).learnable(found, edited: edited, languageCode: "en")

        #expect(found.map(\.new) == [["Man"]])
        #expect(learned.isEmpty)
    }
}
