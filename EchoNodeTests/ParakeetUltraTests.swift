@testable import EchoNode
import FluidAudio
import Foundation
import Testing

/// Parakeet Ultra shares `ParakeetTranscriptionEngine` with v3; what differs
/// is the model it asks for, its experimental placement, its own readiness
/// state, and the `<unk>` marker it leaks into transcripts.
struct ParakeetUltraTests {
    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func timing(_ token: String, at start: TimeInterval) -> TokenTiming {
        TokenTiming(token: token, tokenId: 1, startTime: start, endTime: start + 0.1, confidence: 0.9)
    }

    @Test func strippingUnknownTokenCleansTextAndKeepsTimingsAlignedWithTheWords() {
        let timings = [timing("▁Hello", at: 0), timing("<unk>", at: 0.1), timing("▁world", at: 0.2)]

        let transcript = ParakeetTranscriptionEngine.strippingUnknownToken(
            text: "Hello <unk> world<unk>", tokenTimings: timings
        )

        #expect(transcript.text == "Hello world")
        #expect(transcript.tokenTimings?.map(\.token) == ["▁Hello", "▁world"])
    }

    @Test func strippingUnknownTokenLeavesCleanTranscriptsAlone() {
        let timings = [timing("▁Hallo", at: 0)]

        let transcript = ParakeetTranscriptionEngine.strippingUnknownToken(text: "Hallo", tokenTimings: timings)

        #expect(transcript.text == "Hallo")
        #expect(transcript.tokenTimings?.count == 1)
    }

    @Test func strippingUnknownTokenToleratesMissingTimings() {
        let transcript = ParakeetTranscriptionEngine.strippingUnknownToken(text: "a <unk> b", tokenTimings: nil)

        #expect(transcript.text == "a b")
        #expect(transcript.tokenTimings == nil)
    }

    @Test func ultraAndV3UseDifferentModelFolders() {
        #expect(ParakeetTranscriptionEngine.Model.ultra.repo.folderName != ParakeetTranscriptionEngine.Model.v3.repo.folderName)
    }

    @Test func ultraIsAnExperimentalEngineWithTheSameCapabilitiesAsParakeet() {
        let kind = TranscriptionEngineKind.parakeetUltra
        #expect(kind.isExperimental)
        #expect(!kind.isStreaming)
        for feature in EngineFeature.allCases {
            #expect(kind.supports(feature) == TranscriptionEngineKind.parakeet.supports(feature))
        }
    }

    @Test func ultraSelectionRoundTripsThroughItsPersistedRawValue() {
        #expect(TranscriptionEngineKind(persisted: TranscriptionEngineKind.parakeetUltra.rawValue) == .parakeetUltra)
    }

    @MainActor @Test func ultraIsHiddenUntilExperimentalEnginesAreShownOrItIsSelected() throws {
        let store = try SettingsStore(defaults: makeDefaults())
        #expect(!store.selectableEngines.contains(.parakeetUltra))

        store.transcriptionEngine = .parakeetUltra
        #expect(store.selectableEngines.contains(.parakeetUltra))
    }

    @MainActor @Test func ultraReadinessIsTrackedSeparatelyFromV3() throws {
        let store = try SettingsStore(defaults: makeDefaults())

        store.setModelReady(true, for: .parakeet)

        #expect(store.isModelReady(for: .parakeet))
        #expect(!store.isModelReady(for: .parakeetUltra))
    }
}
