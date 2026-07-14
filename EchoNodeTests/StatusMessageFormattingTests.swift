@testable import EchoNode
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
}
