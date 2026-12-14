@testable import EchoNode
import Foundation
import Testing

struct SpokenLanguagesSelectionTests {
    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test func orderedCodesPutSupportedSystemAndCommonLanguagesFirst() {
        let codes = SpokenLanguagesSelection.orderedCodes(systemCode: "it")
        #expect(Array(codes.prefix(6)) == ["it", "en", "nl", "de", "fr", "es"])
        #expect(Set(codes).count == codes.count)

        let unsupported = SpokenLanguagesSelection.orderedCodes(systemCode: "ja")
        #expect(Array(unsupported.prefix(5)) == ["en", "nl", "de", "fr", "es"])
    }

    @Test func togglingFromAllLanguagesStartsANarrowedSelection() {
        let ordered = SpokenLanguagesSelection.orderedCodes(systemCode: "nl")
        let selected = SpokenLanguagesSelection.toggling("nl", in: nil, orderedCodes: ordered)
        #expect(selected == ["nl"])
    }

    @Test func togglingMaintainsCanonicalOrderAndKeepsAtLeastOneLanguage() {
        let ordered = SpokenLanguagesSelection.orderedCodes(systemCode: "nl")

        // Adding keeps canonical order (nl before en before de).
        let added = SpokenLanguagesSelection.toggling("de", in: ["en", "nl"], orderedCodes: ordered)
        #expect(added == ["nl", "en", "de"])

        // Removing while more than one is selected succeeds.
        let removed = SpokenLanguagesSelection.toggling("en", in: added, orderedCodes: ordered)
        #expect(removed == ["nl", "de"])
        #expect(SpokenLanguagesSelection.canDeselect("nl", in: removed, orderedCodes: ordered))

        // Removing down to one succeeds, then the last remaining language cannot be unchecked.
        let single = SpokenLanguagesSelection.toggling("de", in: removed, orderedCodes: ordered)
        #expect(single == ["nl"])
        #expect(!SpokenLanguagesSelection.canDeselect("nl", in: single, orderedCodes: ordered))
        #expect(SpokenLanguagesSelection.canDeselect("en", in: single, orderedCodes: ordered))
        #expect(SpokenLanguagesSelection.toggling("nl", in: single, orderedCodes: ordered) == ["nl"])
    }

    @Test func unsupportedCodesAndDuplicatesCannotBypassLastLanguageGuard() {
        let ordered = SpokenLanguagesSelection.orderedCodes(systemCode: "en")

        // ["en", "ja"] has only 1 supported language ("en"): unchecking "en" must be blocked and cleaned.
        #expect(SpokenLanguagesSelection.normalized(["en", "ja"], orderedCodes: ordered) == ["en"])
        #expect(!SpokenLanguagesSelection.canDeselect("en", in: ["en", "ja"], orderedCodes: ordered))
        #expect(SpokenLanguagesSelection.toggling("en", in: ["en", "ja"], orderedCodes: ordered) == ["en"])
        #expect(SpokenLanguagesSelection.toggling("nl", in: ["en", "ja"], orderedCodes: ordered) == ["en", "nl"])

        // ["en", "en"] has only 1 unique supported language: unchecking "en" must be blocked and deduplicated.
        #expect(SpokenLanguagesSelection.normalized(["en", "en"], orderedCodes: ordered) == ["en"])
        #expect(!SpokenLanguagesSelection.canDeselect("en", in: ["en", "en"], orderedCodes: ordered))
        #expect(SpokenLanguagesSelection.toggling("en", in: ["en", "en"], orderedCodes: ordered) == ["en"])
        #expect(SpokenLanguagesSelection.toggling("de", in: ["en", "en"], orderedCodes: ordered) == ["en", "de"])
    }

    @Test func summaryFormatsAllEmptySmallAndOverflowLists() {
        let ordered = SpokenLanguagesSelection.orderedCodes(systemCode: "nl")
        let names: [String: String] = ["nl": "NL", "en": "EN", "de": "DE", "fr": "FR"]
        let lookup: (String) -> String = { names[$0] ?? $0 }

        let allSummary = SpokenLanguagesSelection.summary(for: nil, orderedCodes: ordered, displayName: lookup)
        let emptySummary = SpokenLanguagesSelection.summary(for: [], orderedCodes: ordered, displayName: lookup)
        #expect(!allSummary.isEmpty)
        #expect(!emptySummary.isEmpty)
        #expect(allSummary != emptySummary)

        let one = SpokenLanguagesSelection.summary(for: ["en", "ja", "en"], orderedCodes: ordered, displayName: lookup)
        #expect(one == "EN")

        let three = SpokenLanguagesSelection.summary(for: ["nl", "en", "de"], orderedCodes: ordered, displayName: lookup)
        #expect(three.contains("NL") && three.contains("EN") && three.contains("DE"))

        let four = SpokenLanguagesSelection.summary(for: ["nl", "en", "de", "fr"], orderedCodes: ordered, displayName: lookup)
        #expect(four.contains("NL"))
        #expect(four.contains("EN"))
        #expect(four.contains("+2"))
    }

    @Test @MainActor func selectionRoundTripsThroughSettingsStore() throws {
        let defaults = try makeDefaults()
        let ordered = SpokenLanguagesSelection.orderedCodes(systemCode: "nl")
        let store = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
        #expect(store.spokenLanguageCodes == nil)

        store.spokenLanguageCodes = SpokenLanguagesSelection.toggling("nl", in: store.spokenLanguageCodes, orderedCodes: ordered)
        store.spokenLanguageCodes = SpokenLanguagesSelection.toggling("en", in: store.spokenLanguageCodes, orderedCodes: ordered)

        let reloaded = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
        #expect(reloaded.spokenLanguageCodes == ["nl", "en"])

        // Deselecting down to one and attempting to deselect the last persists cleanly.
        reloaded.spokenLanguageCodes = SpokenLanguagesSelection.toggling("en", in: reloaded.spokenLanguageCodes, orderedCodes: ordered)
        reloaded.spokenLanguageCodes = SpokenLanguagesSelection.toggling("nl", in: reloaded.spokenLanguageCodes, orderedCodes: ordered)
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] }).spokenLanguageCodes == ["nl"])

        // Resetting to All languages persists nil.
        reloaded.spokenLanguageCodes = nil
        #expect(SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] }).spokenLanguageCodes == nil)
    }

    @Test @MainActor func spokenLanguagesControlIsIndexedUnderDictation() {
        let entry = SettingsView.searchIndex.first { $0.label == "Languages you speak" }
        #expect(entry?.tab == .dictation)
    }
}
