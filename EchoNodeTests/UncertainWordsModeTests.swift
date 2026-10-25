@testable import EchoNode
import Foundation
import Testing

/// The one-time move from three independent confidence toggles to
/// `UncertainWordsMode`: nobody loses the behavior they had turned on.
@MainActor
struct UncertainWordsModeTests {
    private let highlightKey = "confidenceHighlightingEnabled"
    private let flagKey = "insertionConfidenceMarkerEnabled"
    private let reviewKey = "reviewLowConfidenceBeforeInsertEnabled"

    private func makeDefaults() -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func store(highlight: Bool, flag: Bool, review: Bool) -> SettingsStore {
        let defaults = makeDefaults()
        defaults.set(highlight, forKey: highlightKey)
        defaults.set(flag, forKey: flagKey)
        defaults.set(review, forKey: reviewKey)
        return SettingsStore(defaults: defaults)
    }

    @Test func everyCombinationOfLegacyTogglesMapsToTheStrictestBehaviorTheyHad() {
        struct Case {
            let highlight: Bool
            let flag: Bool
            let review: Bool
            let mode: UncertainWordsMode
        }
        let cases = [
            Case(highlight: false, flag: false, review: false, mode: .off),
            Case(highlight: true, flag: false, review: false, mode: .highlightInHistory),
            Case(highlight: false, flag: true, review: false, mode: .flagAfterInserting),
            Case(highlight: true, flag: true, review: false, mode: .flagAfterInserting),
            Case(highlight: false, flag: false, review: true, mode: .reviewBeforeInserting),
            Case(highlight: true, flag: false, review: true, mode: .reviewBeforeInserting),
            Case(highlight: false, flag: true, review: true, mode: .reviewBeforeInserting),
            Case(highlight: true, flag: true, review: true, mode: .reviewBeforeInserting)
        ]
        for testCase in cases {
            let migrated = store(highlight: testCase.highlight, flag: testCase.flag, review: testCase.review)
            #expect(
                migrated.uncertainWordsMode == testCase.mode,
                "highlight \(testCase.highlight), flag \(testCase.flag), review \(testCase.review)"
            )
        }
    }

    @Test func migrationWritesTheNewKeyAndRemovesTheLegacyToggles() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: highlightKey)
        defaults.set(true, forKey: flagKey)

        _ = SettingsStore(defaults: defaults)

        #expect(defaults.string(forKey: SettingsStore.Keys.uncertainWordsMode) == UncertainWordsMode.flagAfterInserting.rawValue)
        for legacyKey in [highlightKey, flagKey, reviewKey] {
            #expect(defaults.object(forKey: legacyKey) == nil, "\(legacyKey) should be gone once migrated")
        }
    }

    @Test func migrationRunsOnlyOnceSoALaterChangeSticks() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: reviewKey)
        let first = SettingsStore(defaults: defaults)
        #expect(first.uncertainWordsMode == .reviewBeforeInserting)

        first.uncertainWordsMode = .off
        // A legacy toggle reappearing (a downgrade and upgrade, say) must not
        // override the choice made since.
        defaults.set(true, forKey: highlightKey)

        #expect(SettingsStore(defaults: defaults).uncertainWordsMode == .off)
    }

    @Test func aFreshInstallLandsOnOffAndRecordsTheMigrationAsDone() {
        let defaults = makeDefaults()
        let fresh = SettingsStore(defaults: defaults)
        #expect(fresh.uncertainWordsMode == .off)
        #expect(defaults.string(forKey: SettingsStore.Keys.uncertainWordsMode) == UncertainWordsMode.off.rawValue)
    }

    @Test func anUnrecognizedStoredValueFallsBackToOff() {
        let defaults = makeDefaults()
        defaults.set("someFutureMode", forKey: SettingsStore.Keys.uncertainWordsMode)
        #expect(SettingsStore(defaults: defaults).uncertainWordsMode == .off)
    }

    @Test func eachLevelDoesEverythingTheLowerOnesDo() {
        struct Capabilities {
            let highlight: Bool
            let flag: Bool
            let review: Bool
        }
        let capabilities: [UncertainWordsMode: Capabilities] = [
            .off: Capabilities(highlight: false, flag: false, review: false),
            .highlightInHistory: Capabilities(highlight: true, flag: false, review: false),
            .flagAfterInserting: Capabilities(highlight: true, flag: true, review: false),
            .reviewBeforeInserting: Capabilities(highlight: true, flag: true, review: true)
        ]
        for mode in UncertainWordsMode.allCases {
            let expected = capabilities[mode]
            #expect(mode.highlightsInHistory == expected?.highlight, "\(mode) highlight")
            #expect(mode.flagsAfterInserting == expected?.flag, "\(mode) flag")
            #expect(mode.reviewsBeforeInserting == expected?.review, "\(mode) review")
            #expect(mode.tracksWordConfidence == (mode != .off), "\(mode) tracks confidence")
        }
    }

    /// No behavior a user had on before the picker is lost by the migration:
    /// whatever combination they had, the migrated mode does at least that.
    @Test func migrationKeepsEveryBehaviorTheLegacyTogglesHadOn() {
        for bits in 0 ..< 8 {
            let highlight = bits & 1 != 0
            let flag = bits & 2 != 0
            let review = bits & 4 != 0
            let mode = store(highlight: highlight, flag: flag, review: review).uncertainWordsMode

            #expect(!highlight || mode.highlightsInHistory, "highlight lost for \(bits)")
            #expect(!flag || mode.flagsAfterInserting, "post-insert flag lost for \(bits)")
            #expect(!review || mode.reviewsBeforeInserting, "review lost for \(bits)")
            // ...and nothing is switched on that the user never had.
            #expect(mode.tracksWordConfidence == (highlight || flag || review), "confidence tracking for \(bits)")
        }
    }
}
