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
            // M47: Apple Speech now streams (the merged engine), alongside Nemotron.
            #expect(kind.supports(.live) == (kind == .nemotronStreaming || kind == .appleSpeech))
        }
    }

    @Test func onlyAppleSpeechSupportsNoDownload() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.noDownload) == (kind == .appleSpeech))
        }
    }

    /// Nemotron's per-word confidence is a constant upstream, so it must not
    /// advertise a signal it can't deliver.
    @Test func onlyNemotronLacksConfidenceSupport() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.confidence) == (kind != .nemotronStreaming))
        }
    }

    /// M52: Whisper's vocabulary hint is disabled — a severe upstream
    /// WhisperKit bug (argmaxinc/argmax-oss-swift#372) silently empties the
    /// whole transcript whenever `promptTokens` is set, so
    /// `WhisperKitTranscriptionEngine` stopped calling it. Every other
    /// engine's vocabulary boosting (Parakeet/Nemotron CTC, Apple Speech
    /// `contextualStrings`) is unaffected and still supported.
    @Test func onlyWhisperLacksVocabularySupport() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.supports(.vocabulary) == (kind != .whisper))
        }
    }

    @Test func isStreamingMatchesLiveSupport() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.isStreaming == kind.supports(.live))
        }
    }

    @Test func everyEngineHasNonEmptyDisplayNameAndSummary() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(!kind.displayName.isEmpty)
            #expect(!kind.summary.isEmpty)
            #expect(!kind.bestFor.isEmpty)
            #expect(!kind.technicalName.isEmpty)
        }
    }

    // MARK: - M47 engine-merge migration (M47-0)

    /// The retired `appleSpeechStreaming` selection must migrate forward to
    /// the merged `appleSpeech` — a persisted choice is never silently lost.
    @Test func retiredAppleStreamingRawValueMigratesForward() {
        #expect(TranscriptionEngineKind(persisted: "appleSpeechStreaming") == .appleSpeech)
    }

    /// Every still-current raw value decodes to itself through `persisted:`.
    @Test func currentRawValuesRoundTripThroughPersisted() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(TranscriptionEngineKind(persisted: kind.rawValue) == kind)
        }
    }

    /// A genuinely unknown raw value still yields nil (so the caller's
    /// `?? .parakeet` fallback fires) — migration must not swallow garbage.
    @Test func unknownRawValueStaysNil() {
        #expect(TranscriptionEngineKind(persisted: "someFutureEngine") == nil)
    }

    /// Nemotron is the only experimental engine (M47 demotion); the shipped
    /// defaults are not.
    @Test func onlyNemotronIsExperimental() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(kind.isExperimental == (kind == .nemotronStreaming))
        }
    }
}
