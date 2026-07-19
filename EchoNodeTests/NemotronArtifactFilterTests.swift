@testable import EchoNode
import Testing

/// M37. `docs/RESEARCH.md`'s exact reproduced leak, plus the general
/// bracketed-token pattern this filter matches on instead of hardcoding
/// `<unk>` alone.
struct NemotronArtifactFilterTests {
    @Test func stripsTheRealReproducedLeak() {
        let leaked = "Ik ga vanochtend<unk> We zijn het eens over de aanpak."
        let result = NemotronArtifactFilter.stripLeakedTokens(leaked)
        #expect(result == "Ik ga vanochtend We zijn het eens over de aanpak.")
    }

    @Test func leavesOrdinaryTextUnchanged() {
        let text = "The quick brown fox jumps over the lazy dog."
        #expect(NemotronArtifactFilter.stripLeakedTokens(text) == text)
    }

    @Test func stripsMultipleLeakedTokens() {
        let leaked = "Hello<unk> world<blank> today."
        #expect(NemotronArtifactFilter.stripLeakedTokens(leaked) == "Hello world today.")
    }

    @Test func doesNotTouchALoneAngleBracketWithNoClosingMatch() {
        let text = "the temperature < 10 and > 5 outside"
        #expect(NemotronArtifactFilter.stripLeakedTokens(text) == text)
    }

    @Test func emptyTextReturnsUnchanged() {
        #expect(NemotronArtifactFilter.stripLeakedTokens("") == "")
    }

    @Test func leakedTokenAtTheStartIsStripped() {
        let leaked = "<unk> Thank you for calling."
        #expect(NemotronArtifactFilter.stripLeakedTokens(leaked) == "Thank you for calling.")
    }
}
