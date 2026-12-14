@testable import EchoNode
import Testing

struct ListFormatterTests {
    @Test func formatsAPauseAfterEachOrdinal() {
        // Realistic ASR punctuation: a comma after the ordinal word itself.
        let result = ListFormatter.format("First, buy milk, second, get eggs, third, pay rent", language: .english)
        #expect(result == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }

    @Test func formatsOrdinalAndContentInTheSameClause() {
        let result = ListFormatter.format("first buy milk, second get eggs, third pay rent", language: .english)
        #expect(result == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }

    @Test func preservesALeadInSentence() {
        let result = ListFormatter.format("For the shopping list, first, buy milk, second, get eggs", language: .english)
        #expect(result == "For the shopping list:\n1. Buy milk\n2. Get eggs")
    }

    @Test func aSingleOrdinalMentionIsNotTreatedAsAList() {
        let text = "This is my second time doing this, so bear with me"
        #expect(ListFormatter.format(text, language: .english) == text)
    }

    @Test func textWithoutAnyCommasIsUnchanged() {
        let text = "Just a normal sentence with no pauses at all"
        #expect(ListFormatter.format(text, language: .english) == text)
    }

    @Test func supportsNextAndFinallyAsClosers() {
        let result = ListFormatter.format("first, open the app, next, sign in, finally, start dictating", language: .english)
        #expect(result == "1. Open the app\n2. Sign in\n3. Start dictating")
    }

    // MARK: - Decimals, domains and intra-item punctuation

    /// A `.` or `,` is only a clause boundary when whitespace or the end of
    /// the text follows it; otherwise "3.50" and "mail.google.com" were torn
    /// into "3 50" and "mail google com".
    @Test func preservesDecimalsAndDomainNames() {
        let result = ListFormatter.format(
            "First, pay 3.50 euros, second, visit mail.google.com.", language: .english
        )
        #expect(result == "1. Pay 3.50 euros\n2. Visit mail.google.com")
    }

    @Test func keepsAnIntraItemCommaWhenAContinuationClauseIsFoldedIn() {
        let result = ListFormatter.format("first, buy milk, it is cheap, second, get eggs", language: .english)
        #expect(result == "1. Buy milk, it is cheap\n2. Get eggs")
    }

    @Test func keepsASentencePeriodWhenAContinuationClauseIsFoldedIn() {
        let result = ListFormatter.format("First, buy milk. It is cheap. Second, get eggs", language: .english)
        #expect(result == "1. Buy milk. It is cheap\n2. Get eggs")
    }

    @Test func aDecimalInsideTheLeadInDoesNotCreateAClause() {
        let text = "The price is 3.50, but that is not a list"
        #expect(ListFormatter.format(text, language: .english) == text)
    }

    /// Clauses are trimmed with the same whitespace the splitter respects, so
    /// a newline between items cannot stop the second ordinal from matching.
    @Test func formatsItemsSeparatedByNewlines() {
        let result = ListFormatter.format("First, buy milk.\nSecond, buy eggs.", language: .english)
        #expect(result == "1. Buy milk\n2. Buy eggs")
    }

    /// An ordinal with no content must never produce a blank "2. " row.
    @Test func anOrdinalWithoutContentDoesNotProduceABlankItem() {
        let text = "First, buy milk. Second."
        #expect(ListFormatter.format(text, language: .english) == text)
    }

    @Test func aContentlessOrdinalBetweenRealItemsIsDropped() {
        let result = ListFormatter.format("First, buy milk, second, third, pay rent", language: .english)
        #expect(result == "1. Buy milk\n2. Pay rent")
    }

    /// A title abbreviation's period is not a clause boundary; without this,
    /// "Dr. Second" split into "Dr" and a bogus "Second" item.
    @Test func doesNotSplitAfterTitleAbbreviations() {
        let result = ListFormatter.format("First, call Dr. Second for help, second, buy milk.", language: .english)
        #expect(result == "1. Call Dr. Second for help\n2. Buy milk")
        let comparative = ListFormatter.format(
            "First, check the specs vs. Second edition, second, buy milk.", language: .english
        )
        #expect(comparative == "1. Check the specs vs. Second edition\n2. Buy milk")
    }

    /// "etc." usually ends a sentence, so its period must still introduce a
    /// new ordinal — it is deliberately not in the non-splitting list.
    @Test func etcAtTheEndOfAnItemStillAllowsTheNextOrdinal() {
        let result = ListFormatter.format(
            "First, buy milk, eggs, etc. Second, call Mr. Jones.", language: .english
        )
        #expect(result == "1. Buy milk, eggs, etc\n2. Call Mr. Jones")
    }

    // MARK: - Dutch ordinal words (M12)

    @Test func formatsDutchOrdinalWords() {
        let result = ListFormatter.format("eerst, koop melk, tweede, koop eieren, derde, betaal huur", language: .dutch)
        #expect(result == "1. Koop melk\n2. Koop eieren\n3. Betaal huur")
    }

    @Test func englishOrdinalsAreNotRecognizedUnderDutch() {
        let text = "first, buy milk, second, get eggs"
        #expect(ListFormatter.format(text, language: .dutch) == text)
    }

    // MARK: - Dutch "Op N staat/is" positional pattern (M12, live-observed)

    @Test func formatsTheDutchPositionalPattern() {
        let result = ListFormatter.format("op 1 staat brood, op 2 staat kaas, op 3 staat melk", language: .dutch)
        #expect(result == "1. Brood\n2. Kaas\n3. Melk")
    }

    @Test func positionalPatternWorksWithSpelledOutNumbers() {
        let result = ListFormatter.format("op een staat niks, op twee is kaas, op drie is melk", language: .dutch)
        // "een" (one) is deliberately not recognized as a number here (it's
        // also the indefinite article) — only "twee"/"drie" form items.
        #expect(result == "op een staat niks:\n1. Kaas\n2. Melk")
    }

    /// A date expression must not be misread as a list start — the month
    /// name between the number and the verb breaks the required adjacency.
    @Test func positionalPatternDoesNotMatchADateExpression() {
        let text = "Vandaag ga ik winkelen, op 5 mei is het feest"
        #expect(ListFormatter.format(text, language: .dutch) == text)
    }

    // MARK: - German ordinal words (M21)

    @Test func formatsGermanOrdinalWords() {
        let result = ListFormatter.format("erstens, Milch kaufen, zweitens, Eier kaufen, drittens, Miete zahlen", language: .german)
        #expect(result == "1. Milch kaufen\n2. Eier kaufen\n3. Miete zahlen")
    }

    @Test func germanOrdinalsAreNotRecognizedUnderFrench() {
        let text = "erstens, Milch kaufen, zweitens, Eier kaufen"
        #expect(ListFormatter.format(text, language: .french) == text)
    }

    // MARK: - French ordinal words (M21)

    @Test func formatsFrenchOrdinalWords() {
        let result = ListFormatter.format(
            "premièrement, acheter du lait, deuxièmement, acheter des œufs, troisièmement, payer le loyer", language: .french
        )
        #expect(result == "1. Acheter du lait\n2. Acheter des œufs\n3. Payer le loyer")
    }

    // MARK: - Spanish ordinal words (M21)

    @Test func formatsSpanishOrdinalWords() {
        let result = ListFormatter.format("primero, comprar leche, segundo, comprar huevos, tercero, pagar el alquiler", language: .spanish)
        #expect(result == "1. Comprar leche\n2. Comprar huevos\n3. Pagar el alquiler")
    }

    // MARK: - Unknown / other (M12)

    @Test func unknownLanguageRecognizesEitherOrdinalSet() {
        let result = ListFormatter.format("first, buy milk, tweede, koop eieren", language: .unknown)
        #expect(result == "1. Buy milk\n2. Koop eieren")
    }

    @Test func unknownLanguageDoesNotRecognizeGermanOrdinals() {
        // .unknown deliberately stays English+Dutch only (M21).
        let text = "erstens, Milch kaufen, zweitens, Eier kaufen"
        #expect(ListFormatter.format(text, language: .unknown) == text)
    }

    @Test func otherLanguageSkipsListFormattingEntirely() {
        let text = "erstens, Milch kaufen, zweitens, Eier kaufen"
        #expect(ListFormatter.format(text, language: .other) == text)
    }
}
