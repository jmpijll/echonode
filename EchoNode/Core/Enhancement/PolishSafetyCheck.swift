import Foundation
import NaturalLanguage

/// A conservative check, not a semantic guarantee. Always fall back to the text
/// immediately before polish, including an explicitly requested translation.
nonisolated enum PolishSafetyCheck {
    enum Rejection: String {
        case empty, questionChanged, addedSentences, addedLines, languageChanged, lengthRatio, newContent, wordOrder, sentenceCoverage
    }

    struct Decision {
        let text: String
        let rejection: Rejection?
    }

    static func check(input: String, output: String, tone: ToneStyle, editBudgetWordCount: Int? = nil) -> Decision {
        evaluate(
            input: input, output: output, tone: tone,
            inputLanguage: TranscriptLanguageDetector.hypothesis(input),
            outputLanguage: TranscriptLanguageDetector.hypothesis(output), editBudgetWordCount: editBudgetWordCount
        )
    }

    /// Pure decision with injected language evidence. Short, ambiguous or mixed
    /// language text is not rejected on language alone: both confidences need 0.9.
    static func evaluate(
        input: String, output: String, tone: ToneStyle,
        inputLanguage: TranscriptLanguageDetector.Hypothesis?,
        outputLanguage: TranscriptLanguageDetector.Hypothesis?, editBudgetWordCount: Int? = nil
    ) -> Decision {
        func reject(_ reason: Rejection) -> Decision {
            Decision(text: input, rejection: reason)
        }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return reject(.empty) }
        guard input != output else { return Decision(text: output, rejection: nil) }
        let questions = questionCount(input)
        if questions != questionCount(output) {
            return reject(.questionChanged)
        }
        let listItems = spokenListItems(input)
        let outputWords = listItems > 0
            ? output.replacingOccurrences(of: #"(?m)^\s*\d+[.)]\s*"#, with: "", options: .regularExpression) : output
        if nonemptyLines(output) > max(nonemptyLines(input), listItems) {
            return reject(.addedLines)
        }
        let before = words(input)
        let after = words(outputWords)
        let inputSentences = sentenceRanges(input)
        if sentenceRanges(outputWords).count > max(inputSentences.count, listItems),
           questions > 0 || !permitsSentenceSplits(before: before, after: after) {
            return reject(.addedSentences)
        }
        if let inputLanguage, let outputLanguage,
           inputLanguage.confidence >= 0.9, outputLanguage.confidence >= 0.9,
           inputLanguage.languageCode != outputLanguage.languageCode {
            return reject(.languageChanged)
        }
        let ratio = Double(after.count) / Double(max(1, before.count))
        let copyEdit = tone == .keepMyWords || tone == .literal
        // Deletions have much more room than additions: fillers, repetitions and
        // abandoned corrections can legitimately remove most of a dictation.
        if ratio < (copyEdit ? 0.3 : 0.2) || ratio > (copyEdit ? 1.35 : 1.8) {
            return reject(.lengthRatio)
        }
        let original = Set(before)
        if !preservesWordOrder(before: before, after: after, original: original, copyEdit: copyEdit) {
            return reject(.wordOrder)
        }
        let additions = after.filter { !original.contains($0) && !functionWords.contains($0) }.count
        let allAdditions = after.filter { !original.contains($0) }.count
        // Recording groups share the document's original edit allowance;
        // coverage/order/length still use this group's own words. Delivery
        // checks the full document again with the unchanged default budget.
        let budgetWords = max(before.count, editBudgetWordCount ?? before.count)
        if additions > max(copyEdit ? 1 : 3, Int(Double(budgetWords) * (copyEdit ? 0.12 : 0.5))) ||
            allAdditions > max(copyEdit ? 2 : 3, Int(Double(budgetWords) * (copyEdit ? 0.25 : 0.4))) {
            return reject(.newContent)
        }
        if !preservesSentenceCoverage(input: input, sentences: inputSentences, after: Set(after), copyEdit: copyEdit) {
            return reject(.sentenceCoverage)
        }
        return Decision(text: output, rejection: nil)
    }

    /// Global length and subsequence checks cannot notice a missing sentence.
    /// Ignore filler-only fragments and recognized abandoned corrections.
    /// Copy-edit also checks single-sentence groups: isolating a command during
    /// recovery must not make its content exempt. Explicit tones have more room
    /// for lexical movement and retain their existing single-sentence policy.
    private static func preservesSentenceCoverage(
        input: String, sentences: [Range<String.Index>], after: Set<String>, copyEdit: Bool
    ) -> Bool {
        guard copyEdit || sentences.count > 1 else { return true }
        for range in sentences {
            var sentence = String(input[range])
            // Spoken paragraph/line prefixes are formatting instructions, not
            // content that must remain as words in the formatted result.
            sentence = sentence.replacingOccurrences(
                of: #"^\s*(?:new paragraph|new line|nieuwe alinea|nieuwe regel)\b[,:.]?\s*"#,
                with: "", options: [.regularExpression, .caseInsensitive]
            )
            for language in [EnhancementLanguage.english, .dutch, .german, .french, .spanish] {
                sentence = SelfCorrectionResolver.resolve(sentence, language: language)
                sentence = FillerWordRemover.remove(from: sentence, language: language)
            }
            let content = Set(words(sentence)).subtracting(functionWords)
            guard !content.isEmpty else { continue }
            let retained = content.intersection(after).count
            if Double(retained) / Double(content.count) < (copyEdit ? 0.5 : 0.34) {
                return false
            }
        }
        return true
    }

    /// Permit punctuation-only splitting plus the observed English/Dutch
    /// agreement repairs. All other words, including names, numbers, negation
    /// and commands, must keep their counts and order. A few modal inflections
    /// may move for Dutch word order. Auxiliaries/conjunctions may disappear but
    /// never increase. Questions retain the stricter rule at the call site.
    private static func permitsSentenceSplits(before: [String], after: [String]) -> Bool {
        let be = Set("am is are was were be been being ben bent zijn waren".split(whereSeparator: \.isWhitespace).map(String.init))
        let have = Set("have has had heb hebt heeft hebben hadden".split(whereSeparator: \.isWhitespace).map(String.init))
        let conjunctions: Set = ["and", "en"]
        let omitted = be.union(have).union(conjunctions)
        for family in [be, have, Set(["and"]), Set(["en"])]
            where after.filter({ family.contains($0) }).count > before.filter({ family.contains($0) }).count {
            return false
        }
        let inflections = [
            "needs": "need", "wants": "want", "wilt": "wil", "willen": "wil", "moeten": "moet"
        ]
        let original = before.filter { !omitted.contains($0) }.map { inflections[$0] ?? $0 }
        let edited = after.filter { !omitted.contains($0) }.map { inflections[$0] ?? $0 }
        let counts = { (words: [String]) in Dictionary(words.map { ($0, 1) }, uniquingKeysWith: +) }
        guard counts(original) == counts(edited) else { return false }
        let modals: Set = ["need", "want", "wil", "moet"]
        return original.filter { !modals.contains($0) } == edited.filter { !modals.contains($0) }
    }

    /// Ignore newly inflected grammar words when comparing order, and allow
    /// deletions freely. A resolved correction remains a subsequence; swapping
    /// its old and final names does not. Bound the work for long dictations.
    private static func preservesWordOrder(before: [String], after: [String], original: Set<String>, copyEdit: Bool) -> Bool {
        let shared = after.filter { original.contains($0) }
        guard shared.count >= 4, before.count <= 250_000 / shared.count else { return true }
        var lengths = Array(repeating: 0, count: before.count + 1)
        for word in shared {
            var diagonal = 0
            for index in 1 ... before.count {
                let previous = lengths[index]
                lengths[index] = word == before[index - 1] ? diagonal + 1 : max(lengths[index], lengths[index - 1])
                diagonal = previous
            }
        }
        let overlap = Double(lengths[before.count]) / Double(shared.count)
        return overlap >= (copyEdit ? 0.8 : 0.5)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    private static func questionCount(_ text: String) -> Int {
        let marks = text.filter { $0 == "?" || $0 == "？" }.count
        let normalized = text.replacingOccurrences(of: "’", with: "'")
        let cues = normalized.ranges(of: /(?i)\b(?:question mark|vraagteken|fragezeichen|point d'interrogation|signo de interrogación)\b/)
            .count
        return marks + cues
    }

    /// Allow the formatting of an explicitly dictated ordered list. Its spoken
    /// ordinals license that many lines, never extra items or generated prose.
    private static func spokenListItems(_ text: String) -> Int {
        let ordinals = [
            ["first", "second", "third"], ["ten eerste", "ten tweede", "ten derde"],
            ["erstens", "zweitens", "drittens"], ["premièrement", "deuxièmement", "troisièmement"],
            ["primero", "segundo", "tercero"]
        ]
        for sequence in ordinals {
            var position = text.startIndex
            var count = 0
            for ordinal in sequence {
                guard let range = text.range(
                    of: "\\b" + ordinal + "\\b",
                    options: [.regularExpression, .caseInsensitive],
                    range: position ..< text.endIndex
                ) else { break }
                position = range.upperBound
                count += 1
            }
            if count >= 2 {
                return count
            }
        }
        return 0
    }

    private static func nonemptyLines(_ text: String) -> Int {
        text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    private static func sentenceRanges(_ text: String) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex ..< text.endIndex)
    }

    /// Closed-class grammar words in the five measured languages. Inflection of
    /// a content word still counts as one edit; this is deliberately no thesaurus.
    private static let functionWords = Set("""
    a an the i you he she it we they me him her us them my your his its our their
    is am are was were be been being have has had do does did to of in on at by
    for with from and or but that this these those as if than then not no
    de het een ik jij je u hij zij ze wij we jullie hun mijn jouw zijn haar ons
    is ben bent was waren worden wordt werd heb hebt heeft hebben had hadden
    aan op bij voor met van naar en of maar dat dit die deze als niet geen
    der die das ein eine ich du er sie es wir ihr ist bin bist sind seid war waren
    haben hat habe hast hatte hatten zu im in am an auf bei für mit von und oder
    nicht kein keine le la les un une je tu il elle nous vous ils elles est suis
    es sommes êtes sont était étaient ai as a avons avez ont au aux de du des
    à en sur pour avec et ou mais ne pas el los las uno una yo tú él ella nosotros
    vosotros ellos ellas soy eres es somos sois son estoy estás está estamos están
    era eran he ha han había habían al del en por para con y o pero no
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
