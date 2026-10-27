@testable import EchoNode
import Foundation
import Testing

struct StatusMessageFormattingTests {
    @Test func shortPreviewIsUnchanged() {
        #expect(StatusMessageFormatting.truncatedPreview("hello world") == "hello world")
    }

    @Test func longPreviewIsTruncatedWithEllipsis() {
        let long = String(repeating: "a", count: 100)
        let result = StatusMessageFormatting.truncatedPreview(long, maxLength: 60)
        #expect(result.count == 61) // 60 chars + the ellipsis character
        #expect(result.hasSuffix("…"))
    }

    @Test func previewExactlyAtLimitIsUnchanged() {
        let exact = String(repeating: "a", count: 60)
        #expect(StatusMessageFormatting.truncatedPreview(exact, maxLength: 60) == exact)
    }

    @Test func shortErrorIsUnchanged() {
        #expect(StatusMessageFormatting.truncatedError("Something went wrong.") == "Something went wrong.")
    }

    @Test func longErrorIsTruncatedWithEllipsis() {
        let long = String(repeating: "x", count: 300)
        let result = StatusMessageFormatting.truncatedError(long, maxLength: 160)
        #expect(result.count == 161)
        #expect(result.hasSuffix("…"))
    }

    @Test func menuLineBoundsWholeMessageAndRemovesNewlines() {
        let result = StatusMessageFormatting.menuLine("failure: " + String(repeating: "x", count: 100) + "\nnext")
        #expect(result.count <= 60)
        #expect(result.hasSuffix("…"))
        #expect(!result.contains("\n"))
        #expect(StatusMessageFormatting.menuLine("a\nb") == "a b")
    }

    @Test func selectsNewestRecentOutcome() {
        let now = Date(timeIntervalSince1970: 1000)
        let items: [StatusMessageFormatting.Outcome] = [
            .init(date: now.addingTimeInterval(-20), text: "dictation", dictation: "full dictation"),
            .init(date: now.addingTimeInterval(-1), text: "command", dictation: nil),
            .init(date: now.addingTimeInterval(-10), text: "file", dictation: nil)
        ]
        let latest = StatusMessageFormatting.mostRecent(items, now: now)
        #expect(latest?.text == "command")
        #expect(latest?.copyableDictation(historyText: "edited text", isIdle: true) == nil)
        #expect(items[2].copyableDictation(historyText: "edited text", isIdle: true) == nil)
        let failure = StatusMessageFormatting.Outcome(date: now, text: "failed", dictation: nil)
        #expect(failure.copyableDictation(historyText: "edited text", isIdle: true) == nil)
        #expect(StatusMessageFormatting.mostRecent([items[0], failure], now: now)?.text == "failed")
        #expect(StatusMessageFormatting.mostRecent([], now: now) == nil)
        #expect(StatusMessageFormatting
            .mostRecent([.init(date: now.addingTimeInterval(-600), text: "old", dictation: nil)], now: now) == nil)
        #expect(items[0].copyableDictation(historyText: "edited text", isIdle: true) == "edited text")
        #expect(items[0].copyableDictation(historyText: nil, isIdle: true) == nil)
        #expect(items[0].copyableDictation(historyText: "edited text", isIdle: false) == nil)
        #expect(items[0].copyableDictation(historyText: "", isIdle: true) == nil)
        let empty = StatusMessageFormatting.Outcome(date: now, text: "empty", dictation: "")
        #expect(empty.copyableDictation(historyText: "edited text", isIdle: true) == nil)
    }
}
