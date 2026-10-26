@testable import EchoNode
import Foundation
import Testing

/// A fresh install starts on Parakeet Ultra; an install that predates that
/// default keeps Parakeet v3; an explicit choice is never touched.
@MainActor
struct EngineDefaultTests {
    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private let key = SettingsStore.Keys.transcriptionEngine

    @Test func aFreshInstallStartsOnUltra() throws {
        let defaults = try makeDefaults()

        let store = SettingsStore(defaults: defaults)

        #expect(store.transcriptionEngine == .parakeetUltra)
        #expect(defaults.string(forKey: key) == TranscriptionEngineKind.parakeetUltra.rawValue)
        #expect(!store.showExperimentalEngines)
    }

    @Test func anInstallThatFinishedOnboardingWithoutPickingAnEngineStaysOnV3() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: SettingsStore.Keys.hasCompletedOnboarding)

        let store = SettingsStore(defaults: defaults)

        #expect(store.transcriptionEngine == .parakeet)
        #expect(defaults.string(forKey: key) == TranscriptionEngineKind.parakeet.rawValue)
    }

    @Test func anInstallWithADownloadedModelButNoOnboardingFlagStaysOnV3() throws {
        for readyKey in [
            SettingsStore.Keys.parakeetModelReady, SettingsStore.Keys.whisperModelReady,
            SettingsStore.Keys.appleSpeechModelReady, SettingsStore.Keys.nemotronStreamingModelReady
        ] {
            let defaults = try makeDefaults()
            defaults.set(true, forKey: readyKey)

            #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet)
        }
    }

    @Test func anExplicitChoiceIsNeverTouched() throws {
        for engine in TranscriptionEngineKind.allCases {
            let defaults = try makeDefaults()
            defaults.set(engine.rawValue, forKey: key)
            defaults.set(true, forKey: SettingsStore.Keys.hasCompletedOnboarding)

            #expect(SettingsStore(defaults: defaults).transcriptionEngine == engine)
            #expect(defaults.string(forKey: key) == engine.rawValue)
        }
    }

    @Test func aFreshInstallThatFinishesOnboardingStaysOnUltra() throws {
        let defaults = try makeDefaults()
        let first = SettingsStore(defaults: defaults)
        #expect(first.transcriptionEngine == .parakeetUltra)

        first.hasCompletedOnboarding = true
        first.setModelReady(true, for: .parakeetUltra)

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeetUltra)
    }

    @Test func theMigrationRunsOnceEvenWhenTheEngineIsChangedLater() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: SettingsStore.Keys.hasCompletedOnboarding)
        let migrated = SettingsStore(defaults: defaults)
        #expect(migrated.transcriptionEngine == .parakeet)

        migrated.transcriptionEngine = .parakeetUltra

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeetUltra)
    }

    @Test func aValueFromANewerBuildReadsAsV3AndIsLeftAlone() throws {
        let defaults = try makeDefaults()
        defaults.set("someFutureEngine", forKey: key)

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet)
        #expect(defaults.string(forKey: key) == "someFutureEngine")
    }

    @Test func ultraIsNotRevealedAsAnExperimentalEngine() throws {
        let store = try SettingsStore(defaults: makeDefaults())
        store.transcriptionEngine = .parakeet

        #expect(store.selectableEngines.contains(.parakeetUltra))
        #expect(!store.selectableEngines.contains(.nemotronStreaming))
    }
}
