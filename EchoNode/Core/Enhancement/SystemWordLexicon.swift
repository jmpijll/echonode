import AppKit
import NaturalLanguage

/// `WordLexicon` backed by the macOS spell checker and the on-device
/// `NLTagger` name tagger. Both run locally.
struct SystemWordLexicon: WordLexicon {
    func isKnownWord(_ word: String, languageCode: String?) -> Bool {
        let checker = NSSpellChecker.shared
        guard let languageCode,
              let language = checker.availableLanguages.first(where: { $0.hasPrefix(languageCode) })
        else {
            return true
        }
        let misspelled = checker.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        )
        return misspelled.location == NSNotFound
    }

    func isName(_ word: String, in context: String, languageCode: String?) -> Bool {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = context
        if let languageCode {
            tagger.setLanguage(NLLanguage(rawValue: languageCode), range: context.startIndex ..< context.endIndex)
        }
        var found = false
        tagger.enumerateTags(
            in: context.startIndex ..< context.endIndex, unit: .word, scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            guard let tag, [.personalName, .placeName, .organizationName].contains(tag), context[range].contains(word) else {
                return true
            }
            found = true
            return false
        }
        return found
    }
}
