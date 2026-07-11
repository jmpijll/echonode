@testable import EchoNode
import Testing

struct FillerWordRemoverTests {
    @Test func removesStandaloneFillers() {
        #expect(FillerWordRemover.remove(from: "um so I think we should uh go") == "so I think we should go")
    }

    @Test func removesFillerWithTrailingComma() {
        #expect(FillerWordRemover.remove(from: "um, let's start") == "let's start")
    }

    @Test func isCaseInsensitive() {
        #expect(FillerWordRemover.remove(from: "Um this is important") == "this is important")
    }

    @Test func doesNotRemoveFillerSubstringsInsideOtherWords() {
        // "Uhmali" contains "uh" but is not the filler word.
        #expect(FillerWordRemover.remove(from: "This is Uhmali's book") == "This is Uhmali's book")
    }

    @Test func textWithNoFillersIsUnchanged() {
        #expect(FillerWordRemover.remove(from: "Hello world") == "Hello world")
    }
}
