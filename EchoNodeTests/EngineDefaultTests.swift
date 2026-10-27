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

    @Test func anInstallWithAnySavedSettingButUnfinishedOnboardingStaysOnV3() throws {
        let defaults = try makeDefaults()
        defaults.set(UncertainWordsMode.highlightInHistory.rawValue, forKey: SettingsStore.Keys.uncertainWordsMode)
        defaults.set("nl", forKey: SettingsStore.Keys.dictationLanguageCode)

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet)
    }

    @Test func everyCurrentKeyCountsAsProofOfUse() throws {
        for key in SettingsStore.Keys.all where key != SettingsStore.Keys.transcriptionEngine {
            let defaults = try makeDefaults()
            defaults.set(false, forKey: key)

            #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet, "\(key)")
        }
    }

    @Test func aFlagStoredAsFalseStillCountsAsProofOfUse() throws {
        let defaults = try makeDefaults()
        defaults.set(false, forKey: SettingsStore.Keys.parakeetModelReady)

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet)
    }

    @Test func anInstallThatOnlyHasAKeyFromAnEarlierVersionStaysOnV3() throws {
        let legacyKeys = [
            "confidenceHighlightingEnabled", "insertionConfidenceMarkerEnabled", "reviewLowConfidenceBeforeInsertEnabled",
            "appleSpeechStreamingModelReady", "appleSpeechStreamingModelDirectoryPath", "preferLiveTextEngines",
            "preferredInputDeviceUID", "preferBuiltInMicrophone",
            "hotkeyMode", "KeyboardShortcuts_dictation", "KeyboardShortcuts_commandMode"
        ]
        for key in legacyKeys {
            let defaults = try makeDefaults()
            defaults.set(true, forKey: key)

            #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeet, "\(key)")
        }
    }

    @Test func theScratchpadShortcutThatKeyboardShortcutsWritesByItselfIsNotProofOfUse() throws {
        let defaults = try makeDefaults()
        defaults.set("encoded", forKey: "KeyboardShortcuts_scratchpad")

        #expect(SettingsStore(defaults: defaults).transcriptionEngine == .parakeetUltra)
    }

    @Test func theEngineIsDecidedBeforeTheOtherMigrationsTouchTheKeys() throws {
        let fresh = try makeDefaults()
        _ = SettingsStore(defaults: fresh)
        // The uncertain-words migration writes its key on every first launch.
        #expect(fresh.object(forKey: SettingsStore.Keys.uncertainWordsMode) != nil)
        #expect(fresh.string(forKey: SettingsStore.Keys.transcriptionEngine) == TranscriptionEngineKind.parakeetUltra.rawValue)

        let legacyOnly = try makeDefaults()
        legacyOnly.set(true, forKey: UncertainWordsMode.LegacyKeys.highlight)
        _ = SettingsStore(defaults: legacyOnly)
        // That same migration removes the legacy key; the engine was pinned first.
        #expect(legacyOnly.object(forKey: UncertainWordsMode.LegacyKeys.highlight) == nil)
        #expect(legacyOnly.string(forKey: SettingsStore.Keys.transcriptionEngine) == TranscriptionEngineKind.parakeet.rawValue)
    }

    /// `Keys.all` is what makes a key count as proof of use, so a key added
    /// to `SettingsStore.Keys` without being listed there would silently let
    /// an old install through to the new default.
    @Test func theKeyListCoversEveryKeyDeclared() throws {
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(
            of: "EchoNodeTests/EngineDefaultTests.swift", with: "EchoNode/UI/Settings/SettingsStore.swift"
        ), encoding: .utf8)
        let enumBody = try #require(source.components(separatedBy: "enum Keys {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first)
        // Every `static let` must parse as `static let name[: String] = "value"`;
        // one that doesn't fails the test instead of being silently skipped.
        let declaration = #"^\s*static let\s+\w+\s*(?::\s*String\s*)?=\s*"([^"]*)"\s*(?://.*)?$"#
        let declared = enumBody.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.range(of: #"^\s*static\s+let\b"#, options: .regularExpression) != nil else { return nil }
            guard let match = try? NSRegularExpression(pattern: declaration)
                .firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                let value = Range(match.range(at: 1), in: line)
            else {
                Issue.record("Cannot parse this SettingsStore.Keys declaration: \(line)")
                return nil
            }
            return String(line[value])
        }
        #expect(declared.count > 30)
        #expect(Set(declared) == Set(SettingsStore.Keys.all))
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
