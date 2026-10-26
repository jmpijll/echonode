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

    @MainActor @Test func onboardingShowsUltraWhenItIsSelectedOrRevealedAndNotOtherwise() throws {
        let store = try SettingsStore(defaults: makeDefaults())
        #expect(!EngineStepView.engines(offering: store.selectableEngines).contains(.parakeetUltra))

        store.showExperimentalEngines = true
        #expect(EngineStepView.engines(offering: store.selectableEngines).contains(.parakeetUltra))

        store.showExperimentalEngines = false
        store.transcriptionEngine = .parakeetUltra
        #expect(EngineStepView.engines(offering: store.selectableEngines).contains(.parakeetUltra))
    }

    @Test func onboardingOrderCoversEveryEngineKind() {
        let shown = EngineStepView.engines(offering: TranscriptionEngineKind.allCases)
        #expect(Set(shown) == Set(TranscriptionEngineKind.allCases))
        #expect(shown.count == TranscriptionEngineKind.allCases.count)
    }
}
