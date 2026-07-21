@testable import EchoNode
import Testing

/// M39: `EngineFeature`'s support matrix is the one new piece of pure logic
/// this milestone added (the streaming engines themselves need a real
/// signed app/Speech framework, matching every other engine's own
/// "no unit tests for real system state" precedent — see `docs/RESEARCH.md`'s
/// M39 entry).
struct TranscriptionEngineKindTests {
    @Test func onlyStreamingEnginesSupportLive() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.live) == (kind == .nemotronStreaming || kind == .appleSpeechStreaming))
        }
    }

    @Test func onlyAppleSpeechEnginesSupportNoDownload() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.noDownload) == (kind == .appleSpeech || kind == .appleSpeechStreaming))
        }
    }

    @Test func everyEngineSupportsVocabularyAndConfidence() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.vocabulary))
            #expect(kind.supports(.confidence))
        }
    }

    @Test func isStreamingMatchesLiveSupport() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.isStreaming == kind.supports(.live))
        }
    }

    /// Locale-independent (see `DictationLanguageTests`'s own note on why):
    /// what matters is that the two Apple Speech entries — sharing a vendor,
    /// unlike every other pair — never collide, whatever language the
    /// String Catalog resolves to.
    @Test func appleSpeechVariantsHaveDistinctNames() {
        #expect(TranscriptionEngineKind.appleSpeech.displayName != TranscriptionEngineKind.appleSpeechStreaming.displayName)
        #expect(TranscriptionEngineKind.appleSpeech.technicalName != TranscriptionEngineKind.appleSpeechStreaming.technicalName)
    }

    @Test func everyEngineHasNonEmptyDisplayNameAndSummary() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(!kind.displayName.isEmpty)
            #expect(!kind.summary.isEmpty)
            #expect(!kind.technicalName.isEmpty)
        }
    }
}
