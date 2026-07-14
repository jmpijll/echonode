@testable import EchoNode
import Testing

struct ModelPreparingStatusTests {
    /// Locale-independent by design (see AGENTS.md) — `String(localized:)`
    /// resolves to whatever the test runner's system language is, so this
    /// only checks the interpolated percentage made it into the message,
    /// not the surrounding localized wording.
    @Test func messageIncludesThePercentage() {
        #expect(ModelPreparingStatus.message(progress: 0.5).contains("50"))
        #expect(ModelPreparingStatus.message(progress: 0).contains("0"))
        #expect(ModelPreparingStatus.message(progress: 1).contains("100"))
    }
}
