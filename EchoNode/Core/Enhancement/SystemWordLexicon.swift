import AppKit
import NaturalLanguage

/// `WordLexicon` backed by the macOS spell checker and the on-device
/// `NLTagger` name tagger. Both run locally.
struct SystemWordLexicon: WordLexicon {
    func isKnownWord(_ word: String, languageCode: String?) -> Bool {
        let checker = NSSpellChecker.shared
        // The exact code or its own `_`/`-` locale variant, never a bare
        // prefix: "e" must not silently stand in for "en_GB" (or "en").
        guard let languageCode,
              let language = checker.availableLanguages.first(where: {
                  $0 == languageCode || $0.hasPrefix("\(languageCode)_") || $0.hasPrefix("\(languageCode)-")
              })
        else {
            return true
        }
        let misspelled = checker.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        )
        return misspelled.location == NSNotFound
    }

    func isName(_ word: String, at range: NSRange, in context: String, languageCode: String?) -> Bool {
        let whole = NSRange(location: 0, length: context.utf16.count)
        guard range.location != NSNotFound, range.length > 0, NSIntersectionRange(range, whole) == range,
              (context as NSString).substring(with: range) == word
        else {
            return false
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = context
        if let languageCode {
            tagger.setLanguage(NLLanguage(rawValue: languageCode), range: context.startIndex ..< context.endIndex)
        }
        var found = false
        tagger.enumerateTags(
            in: context.startIndex ..< context.endIndex, unit: .word, scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, tokenRange in
            guard let tag, [.personalName, .placeName, .organizationName].contains(tag),
                  Self.isWholeWord(range, within: NSRange(tokenRange, in: context), of: context as NSString)
            else {
                return true
            }
            found = true
            return false
        }
        return found
    }

    /// `word` lies inside `token` and is one of its whole words: a joined name
    /// like "Manchester United" holds "Manchester", but "Manchester" never holds "Man".
    private static func isWholeWord(_ word: NSRange, within token: NSRange, of text: NSString) -> Bool {
        guard NSIntersectionRange(word, token) == word else { return false }
        let startsWord = word.location == token.location || isSpace(text.character(at: word.location - 1))
        let endsWord = NSMaxRange(word) == NSMaxRange(token) || isSpace(text.character(at: NSMaxRange(word)))
        return startsWord && endsWord
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
    }
}
