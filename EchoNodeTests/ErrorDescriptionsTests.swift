@testable import EchoNode
import Testing

/// `TranscriptionError`/`AudioCaptureError` gained `LocalizedError`
/// conformance in the M11 "nothing fails silently" pass so a raw
/// `EchoNode.TranscriptionError error 0.`-style message (the exact v0.9.2
/// bug) can never reach the user again if either is ever surfaced directly.
/// Locale-independent per AGENTS.md — only checks a friendly description
/// exists, not its localized wording.
struct ErrorDescriptionsTests {
    @Test func transcriptionErrorHasAFriendlyDescription() {
        let description = TranscriptionError.notReady.errorDescription
        #expect(description != nil)
        #expect(!(description ?? "").isEmpty)
        #expect(description?.contains("EchoNode.TranscriptionError") == false)
    }

    @Test func audioCaptureErrorHasAFriendlyDescription() {
        let description = AudioCaptureError.inputUnavailable.errorDescription
        #expect(description != nil)
        #expect(!(description ?? "").isEmpty)
    }
}
