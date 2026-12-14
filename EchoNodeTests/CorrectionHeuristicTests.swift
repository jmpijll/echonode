@testable import EchoNode
import Testing

struct CorrectionHeuristicTests {
    @Test func shortDifferentSelectionAndResultIsACorrection() {
        #expect(CorrectionHeuristic.isLikelyCorrection(selection: "jimmy", result: "Jamie"))
    }

    @Test func shortMultiWordNameIsStillACorrection() {
        #expect(CorrectionHeuristic.isLikelyCorrection(selection: "Sequel database", result: "SQL database"))
    }

    @Test func noSelectionIsNeverACorrection() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: nil, result: "Jamie"))
    }

    @Test func emptySelectionIsNeverACorrection() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "", result: "Jamie"))
    }

    @Test func identicalSelectionAndResultIsNotACorrection() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "Jamie", result: "Jamie"))
    }

    @Test func caseOnlyDifferenceIsNotACorrection() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "jamie", result: "Jamie"))
    }

    @Test func longSelectionIsNotACorrection() {
        let longSelection = "This is a much longer sentence that a user might select for a general rewrite"
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: longSelection, result: "Shorter version"))
    }

    @Test func longResultIsNotACorrection() {
        let longResult = "This is a much longer rewritten sentence with several additional words in it"
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "short", result: longResult))
    }

    @Test func tooManyWordsIsNotACorrection() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "one two three four", result: "Jamie"))
    }

    // MARK: - Whitespace edge cases (macOS double-click selections)

    @Test func surroundingWhitespaceDoesNotHideIdenticalText() {
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "Jamie ", result: " Jamie\n"))
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "jamie\t", result: "Jamie"))
    }

    @Test func aTrailingSpaceOnTheSelectionStillLearnsARealCorrection() {
        #expect(CorrectionHeuristic.isLikelyCorrection(selection: "jimmy ", result: "Jamie"))
        #expect(CorrectionHeuristic.isLikelyCorrection(selection: " jimmy\n", result: "Jamie\n"))
    }

    @Test func newlinesAndTabsSeparateWordsJustLikeSpaces() {
        #expect(CorrectionHeuristic.isLikelyCorrection(selection: "Sequel\tdatabase", result: "SQL base"))
        #expect(!CorrectionHeuristic.isLikelyCorrection(selection: "one\ntwo\tthree four", result: "Jamie"))
    }
}
