@testable import EchoNode
import Foundation
import Testing

/// Which inserted words the user replaced, from plain before/after strings in
/// English, Dutch and German. No Accessibility, no lexicon.
struct CorrectionExtractorTests {
    private func whole(_ text: String) -> NSRange {
        NSRange(location: 0, length: text.utf16.count)
    }

    private func replacements(_ before: String, _ after: String, span: NSRange? = nil) -> [WordReplacement] {
        CorrectionExtractor.replacements(before: before, after: after, span: span ?? whole(before))
    }

    @Test(arguments: [
        ("Tell Jon about the meeting tomorrow", "Tell John about the meeting tomorrow", "Jon", "John"),
        ("Bel sjoert morgen over de offerte", "Bel Sjoerd morgen over de offerte", "sjoert", "Sjoerd"),
        ("Frag Herrn Schmitt wegen der Rechnung", "Frag Herrn Schmidt wegen der Rechnung", "Schmitt", "Schmidt"),
        ("Ik woon in Lijden sinds vorig jaar", "Ik woon in Leiden sinds vorig jaar", "Lijden", "Leiden"),
        ("Wir treffen Jürgen um drei", "Wir treffen Jörgen um drei", "Jürgen", "Jörgen")
    ])
    func oneReplacedWordIsFoundInEveryLanguage(before: String, after: String, old: String, new: String) {
        #expect(replacements(before, after).map(\.old) == [[old]])
        #expect(replacements(before, after).map(\.new) == [[new]])
    }

    @Test func severalWordsReplacedByOneAreOneReplacement() {
        let found = replacements("We deploy it on cuba netties tonight", "We deploy it on Kubernetes tonight")
        #expect(found.map(\.old) == [["cuba", "netties"]])
        #expect(found.map(\.new) == [["Kubernetes"]])
    }

    @Test func twoSeparateCorrectionsAreBothFound() {
        let found = replacements("Ask jon and mary about the plan", "Ask John and Marie about the plan")
        #expect(found.map(\.new) == [["John"], ["Marie"]])
    }

    @Test func aNameFixedMidWordGrowsToTheWholeWord() {
        let found = replacements("Hi Jonathon", "Hi Jonathan")
        #expect(found.map(\.old) == [["Jonathon"]])
        #expect(found.map(\.new) == [["Jonathan"]])
    }

    @Test func aChangeOutsideTheInsertedSpanIsIgnored() {
        let before = "Dear Sam, thanks Jon for the report"
        let span = NSRange(location: 11, length: before.utf16.count - 11)
        // The user retyped the greeting, which EchoNode did not insert.
        #expect(replacements(before, "Hi Sam, thanks Jon for the report", span: span).isEmpty)
    }

    @Test func aReplacementThatReachesOutsideTheSpanIsIgnored() {
        let before = "Dear Sam, thanks Jon for the report"
        let span = NSRange(location: 11, length: before.utf16.count - 11)
        // "Sam, thanks" → "Samuel, cheers" straddles the span's start.
        #expect(replacements(before, "Dear Samuel, cheers Jon for the report", span: span).isEmpty)
    }

    @Test func anEarlierIdenticalWordOutsideTheSpanIsNotTheInsertedOne() {
        let before = "Jon asked. Tell jon the news"
        let span = NSRange(location: 12, length: before.utf16.count - 12)
        #expect(replacements(before, "John asked. Tell jon the news", span: span).isEmpty)
        #expect(replacements(before, "Jon asked. Tell John the news", span: span).map(\.new) == [["John"]])
    }

    @Test func plainInsertionsAndDeletionsAreNotReplacements() {
        #expect(replacements("Tell Jon", "Tell Jon today please").isEmpty)
        #expect(replacements("Tell Jon today", "Tell Jon").isEmpty)
        #expect(replacements("Tell Jon", "Tell Jon").isEmpty)
    }

    @Test func aRewrittenParagraphIsNotACorrection() {
        let before = (0 ..< 800).map { "word\($0)" }.joined(separator: " ")
        let after = (0 ..< 800).map { "other\($0)" }.joined(separator: " ")
        #expect(replacements(before, after).isEmpty)
    }

    @Test func offsetsStayRightAfterEmojiAndAccents() {
        let before = "👋 Café Jon 🙂 here"
        let found = replacements(before, "👋 Café John 🙂 here")
        #expect(found.map(\.old) == [["Jon"]])
        let range = found[0].oldRange
        #expect((before as NSString).substring(with: range) == "Jon")
    }

    @Test func anImpossibleSpanFindsNothing() {
        #expect(replacements("Tell Jon", "Tell John", span: NSRange(location: -1, length: 3)).isEmpty)
        #expect(replacements("Tell Jon", "Tell John", span: NSRange(location: 4, length: 99)).isEmpty)
        #expect(replacements("Tell Jon", "Tell John", span: NSRange(location: NSNotFound, length: 0)).isEmpty)
    }

    @Test func theEditedTextHasEachReplacementApplied() {
        let inserted = "Ask jon and mary about it"
        let span = whole(inserted)
        let found = CorrectionExtractor.replacements(before: inserted, after: "Ask John and Marie about it", span: span)
        #expect(CorrectionExtractor.editedText(inserted: inserted, span: span, replacements: found).text == "Ask John and Marie about it")
    }

    @Test func theEditedTextIsBuiltFromTheInsertedTextOnly() {
        let before = "Notes: secret plan. Tell jon now"
        let span = NSRange(location: 20, length: before.utf16.count - 20)
        let inserted = (before as NSString).substring(with: span)
        let found = CorrectionExtractor.replacements(before: before, after: "Notes: secret plan. Tell John now", span: span)
        let edited = CorrectionExtractor.editedText(inserted: inserted, span: span, replacements: found)
        #expect(edited.text == "Tell John now")
    }
}
