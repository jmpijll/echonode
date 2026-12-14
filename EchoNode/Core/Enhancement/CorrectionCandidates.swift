import Foundation
import NaturalLanguage

/// One place where the user replaced words EchoNode had inserted.
struct WordReplacement: Equatable {
    /// The inserted words that were taken out.
    let old: [String]
    /// The words typed in their place.
    let new: [String]
    /// Where `old` sat in the text as inserted (UTF-16), from the first to the
    /// last replaced word.
    let oldRange: NSRange
}

/// The inserted text with the user's corrections applied.
struct EditedText: Equatable {
    let text: String
    /// For each replacement, the range of each of its new words in `text`.
    let newWordRanges: [[NSRange]]
}

/// A word the user typed over a mishearing, and what it replaced.
struct LearnedCandidate: Equatable {
    let word: String
    let heard: String
}

/// Finds which of the words EchoNode inserted the user replaced, from the
/// field as it was right after insertion and as it reads now. Plain text in,
/// plain values out: no Accessibility, no storage.
enum CorrectionExtractor {
    /// The most text (UTF-16 units) and words either side of the changed
    /// region that are compared; a bigger edit is a rewrite, not a correction.
    private static let maxRegionUnits = 4000
    private static let maxRegionWords = 300

    private struct Token {
        let text: String
        let range: NSRange
    }

    /// Word-for-word replacements inside `span` (the inserted text's range in
    /// `before`). A replacement that touches anything outside the span, a pure
    /// insertion and a pure deletion are not reported.
    static func replacements(before: String, after: String, span: NSRange) -> [WordReplacement] {
        let old = Array(before.utf16)
        let new = Array(after.utf16)
        guard span.location >= 0, span.length >= 0, span.location <= old.count - span.length else { return [] }

        var prefix = 0
        while prefix < min(old.count, new.count), old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        // Grow the changed region to whole words: "Jon" → "John" shares "Jo".
        var start = prefix
        var oldEnd = old.count - suffix
        var newEnd = new.count - suffix
        while start > 0, isWordUnit(old[start - 1]) {
            start -= 1
        }
        while oldEnd < old.count, isWordUnit(old[oldEnd]) {
            oldEnd += 1
            newEnd += 1
        }
        guard oldEnd > start, newEnd > start,
              oldEnd - start <= maxRegionUnits, newEnd - start <= maxRegionUnits
        else {
            return []
        }

        let oldTokens = tokens(in: Array(old[start ..< oldEnd]), offset: start)
        let newTokens = tokens(in: Array(new[start ..< newEnd]), offset: start)
        guard oldTokens.count <= maxRegionWords, newTokens.count <= maxRegionWords else { return [] }

        return runs(oldTokens.map(\.text), newTokens.map(\.text)).compactMap { run in
            let removed = Array(oldTokens[run.old])
            let added = Array(newTokens[run.new])
            guard let first = removed.first, let last = removed.last, !added.isEmpty,
                  removed.allSatisfy({ NSIntersectionRange($0.range, span) == $0.range })
            else {
                return nil
            }
            return WordReplacement(
                old: removed.map(\.text), new: added.map(\.text),
                oldRange: NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
            )
        }
    }

    /// `inserted` with each replacement applied, for reading the corrected
    /// words in their sentence, and where each corrected word ended up in it.
    /// Built only from the inserted text and the words the user typed over it,
    /// never from the rest of the field.
    static func editedText(inserted: String, span: NSRange, replacements: [WordReplacement]) -> EditedText {
        let text = NSMutableString(string: inserted)
        var ranges = [[NSRange]](repeating: [], count: replacements.count)
        var shift = 0
        for index in replacements.indices.sorted(by: { replacements[$0].oldRange.location < replacements[$1].oldRange.location }) {
            let replacement = replacements[index]
            let local = NSRange(location: replacement.oldRange.location - span.location + shift, length: replacement.oldRange.length)
            guard local.location >= 0, NSMaxRange(local) <= text.length else { continue }
            text.replaceCharacters(in: local, with: replacement.new.joined(separator: " "))
            var cursor = local.location
            ranges[index] = replacement.new.map { word in
                defer { cursor += word.utf16.count + 1 }
                return NSRange(location: cursor, length: word.utf16.count)
            }
            shift += replacement.new.joined(separator: " ").utf16.count - local.length
        }
        return EditedText(text: text as String, newWordRanges: ranges)
    }

    // MARK: - Words

    private static func tokens(in units: [UInt16], offset: Int) -> [Token] {
        let string = String(utf16CodeUnits: units, count: units.count)
        var result: [Token] = []
        string.enumerateSubstrings(in: string.startIndex..., options: .byWords) { word, range, _, _ in
            guard let word else { return }
            let local = NSRange(range, in: string)
            result.append(Token(text: word, range: NSRange(location: local.location + offset, length: local.length)))
        }
        return result
    }

    private static func isWordUnit(_ unit: UInt16) -> Bool {
        if (0xD800 ... 0xDFFF).contains(unit) {
            return true
        }
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.alphanumerics.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar)
            || scalar == "'" || scalar == "\u{2019}"
    }

    // MARK: - Diff

    private struct Run {
        let old: Range<Int>
        let new: Range<Int>
    }

    /// The stretches where `old` and `new` differ, from a longest common
    /// subsequence of their words.
    private static func runs(_ old: [String], _ new: [String]) -> [Run] {
        let oldCount = old.count
        let newCount = new.count
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: newCount + 1), count: oldCount + 1)
        for row in stride(from: oldCount - 1, through: 0, by: -1) {
            for column in stride(from: newCount - 1, through: 0, by: -1) {
                lengths[row][column] = old[row] == new[column]
                    ? lengths[row + 1][column + 1] + 1
                    : max(lengths[row + 1][column], lengths[row][column + 1])
            }
        }
        var result: [Run] = []
        var oldIndex = 0
        var newIndex = 0
        var runStart: (old: Int, new: Int)?
        func close() {
            if let start = runStart {
                result.append(Run(old: start.old ..< oldIndex, new: start.new ..< newIndex))
                runStart = nil
            }
        }
        while oldIndex < oldCount || newIndex < newCount {
            if oldIndex < oldCount, newIndex < newCount, old[oldIndex] == new[newIndex] {
                close()
                oldIndex += 1
                newIndex += 1
                continue
            }
            if runStart == nil {
                runStart = (oldIndex, newIndex)
            }
            if newIndex < newCount, oldIndex == oldCount || lengths[oldIndex][newIndex + 1] >= lengths[oldIndex + 1][newIndex] {
                newIndex += 1
            } else {
                oldIndex += 1
            }
        }
        close()
        return result
    }
}

/// What the system knows about a word. Faked in tests; the real one asks the
/// spell checker and the on-device name tagger, nothing that leaves the Mac.
protocol WordLexicon {
    /// Whether `word` is an ordinary word of the language. When the language
    /// cannot be checked this is `true`, which keeps the answer conservative.
    func isKnownWord(_ word: String, languageCode: String?) -> Bool
    /// Whether the occurrence of `word` at `range` in `context` is, by itself,
    /// a person, place or organisation. Any other occurrence of the same
    /// letters, or a name that merely contains them, does not count.
    func isName(_ word: String, at range: NSRange, in context: String, languageCode: String?) -> Bool
}

/// Decides which replaced words are worth adding to the Vocabulary: names and
/// uncommon terms that look like a mishearing was fixed, never common words.
struct CorrectionCandidateFilter {
    let lexicon: any WordLexicon

    /// The longest phrase of mis-transcribed words one corrected word may replace.
    private static let maxHeardWords = 3
    /// How far (as a share of the longer spelling) a correction may be from
    /// what was heard before it is a different word, not a fix.
    private static let maxDistance = 0.6

    func learnable(_ replacements: [WordReplacement], edited: EditedText, languageCode: String?) -> [LearnedCandidate] {
        var seen = Set<String>()
        let pairs = replacements.enumerated().flatMap { index, replacement in
            Self.pairs(replacement, ranges: edited.newWordRanges.indices.contains(index) ? edited.newWordRanges[index] : [])
        }
        return pairs.compactMap { pair in
            let candidate = pair.candidate
            guard Self.looksLikeNameOrTerm(candidate.word),
                  Self.isPlausibleFix(heard: candidate.heard, word: candidate.word),
                  !lexicon.isKnownWord(candidate.word, languageCode: languageCode)
                  || lexicon.isName(candidate.word, at: pair.range, in: edited.text, languageCode: languageCode),
                  seen.insert(candidate.word.lowercased()).inserted
            else {
                return nil
            }
            return candidate
        }
    }

    private struct Pair {
        let candidate: LearnedCandidate
        /// Where the corrected word sits in the edited text; invalid when unknown.
        let range: NSRange
    }

    /// One heard phrase per corrected word: several words replaced by one, or
    /// the same number of words replaced one for one.
    private static func pairs(_ replacement: WordReplacement, ranges: [NSRange]) -> [Pair] {
        let old = replacement.old
        let new = replacement.new
        func range(_ index: Int) -> NSRange {
            ranges.indices.contains(index) ? ranges[index] : NSRange(location: NSNotFound, length: 0)
        }
        if new.count == 1, old.count <= maxHeardWords {
            return [Pair(candidate: LearnedCandidate(word: new[0], heard: old.joined(separator: " ")), range: range(0))]
        }
        if old.count == new.count, old.count <= maxHeardWords {
            return new.indices.map { Pair(candidate: LearnedCandidate(word: new[$0], heard: old[$0]), range: range($0)) }
        }
        return []
    }

    /// Letters (with inner apostrophes and hyphens) only, 3 to 32 graphemes,
    /// starting or containing a capital: a lower-case word is never learned.
    static func looksLikeNameOrTerm(_ word: String) -> Bool {
        // A decomposed (NFD) "René" ends in a combining accent scalar, which
        // is not a letter; composed first so it passes exactly like the NFC
        // spelling. macOS field text is not guaranteed to be composed.
        let characters = Array(word.precomposedStringWithCanonicalMapping)
        guard (3 ... 32).contains(characters.count) else { return false }

        let inner: Set<Character> = ["'", "\u{2019}", "-"]
        var hasUppercase = false
        for (index, character) in characters.enumerated() {
            if inner.contains(character) {
                guard index > 0, index < characters.count - 1 else { return false }
                continue
            }
            // Count graphemes, not scalars: CharacterSet.letters also matches
            // combining marks, so "A\u{20DD}\u{20DD}" would otherwise pass as
            // three letters even though it is one grapheme. A letter grapheme
            // has a letter base and only combining marks after it.
            let scalars = Array(character.unicodeScalars)
            guard let base = scalars.first,
                  CharacterSet.letters.contains(base), !CharacterSet.nonBaseCharacters.contains(base),
                  scalars.dropFirst().allSatisfy({ CharacterSet.nonBaseCharacters.contains($0) })
            else {
                return false
            }
            if CharacterSet.uppercaseLetters.contains(base), !CharacterSet.nonBaseCharacters.contains(base) {
                hasUppercase = true
            }
        }
        return hasUppercase
    }

    /// The corrected word differs from what was heard, and not so much that it
    /// is a rewrite ("someone" → "Sarah").
    static func isPlausibleFix(heard: String, word: String) -> Bool {
        let heardLetters = letters(heard)
        let wordLetters = letters(word)
        guard !wordLetters.isEmpty, heard != word else { return false }
        let longest = max(heardLetters.count, wordLetters.count)
        return Double(distance(heardLetters, wordLetters)) / Double(longest) <= maxDistance
    }

    private static func letters(_ text: String) -> [Character] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter(\.isLetter)
    }

    private static func distance(_ first: [Character], _ second: [Character]) -> Int {
        var previous = Array(0 ... second.count)
        for (index, left) in first.enumerated() {
            var row = [index + 1]
            for (other, right) in second.enumerated() {
                row.append(min(previous[other + 1] + 1, row[other] + 1, previous[other] + (left == right ? 0 : 1)))
            }
            previous = row
        }
        return previous[second.count]
    }
}
