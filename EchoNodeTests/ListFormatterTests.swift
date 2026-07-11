@testable import EchoNode
import Testing

struct ListFormatterTests {
    @Test func formatsAPauseAfterEachOrdinal() {
        // Realistic ASR punctuation: a comma after the ordinal word itself.
        let result = ListFormatter.format("First, buy milk, second, get eggs, third, pay rent")
        #expect(result == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }

    @Test func formatsOrdinalAndContentInTheSameClause() {
        let result = ListFormatter.format("first buy milk, second get eggs, third pay rent")
        #expect(result == "1. Buy milk\n2. Get eggs\n3. Pay rent")
    }

    @Test func preservesALeadInSentence() {
        let result = ListFormatter.format("For the shopping list, first, buy milk, second, get eggs")
        #expect(result == "For the shopping list:\n1. Buy milk\n2. Get eggs")
    }

    @Test func aSingleOrdinalMentionIsNotTreatedAsAList() {
        let text = "This is my second time doing this, so bear with me"
        #expect(ListFormatter.format(text) == text)
    }

    @Test func textWithoutAnyCommasIsUnchanged() {
        let text = "Just a normal sentence with no pauses at all"
        #expect(ListFormatter.format(text) == text)
    }

    @Test func supportsNextAndFinallyAsClosers() {
        let result = ListFormatter.format("first, open the app, next, sign in, finally, start dictating")
        #expect(result == "1. Open the app\n2. Sign in\n3. Start dictating")
    }
}
