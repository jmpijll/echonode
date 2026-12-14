@testable import EchoNode
import Foundation
import Testing

struct SpokenLanguagesSelectionTests {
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
        #expect(SpokenLanguagesSelection.canDeselect("nl", in: removed))

        // Removing down to one succeeds, then the last remaining language cannot be unchecked.
        let single = SpokenLanguagesSelection.toggling("de", in: removed, orderedCodes: ordered)
        #expect(single == ["nl"])
        #expect(!SpokenLanguagesSelection.canDeselect("nl", in: single))
        #expect(SpokenLanguagesSelection.canDeselect("en", in: single))
        #expect(SpokenLanguagesSelection.toggling("nl", in: single, orderedCodes: ordered) == ["nl"])
    }

    @Test func summaryFormatsAllEmptySmallAndOverflowLists() {
        let names: [String: String] = ["nl": "NL", "en": "EN", "de": "DE", "fr": "FR"]
        let lookup: (String) -> String = { names[$0] ?? $0 }

        let allSummary = SpokenLanguagesSelection.summary(for: nil, displayName: lookup)
        let emptySummary = SpokenLanguagesSelection.summary(for: [], displayName: lookup)
        #expect(!allSummary.isEmpty)
        #expect(!emptySummary.isEmpty)
        #expect(allSummary != emptySummary)

        let one = SpokenLanguagesSelection.summary(for: ["nl"], displayName: lookup)
        #expect(one == "NL")

        let three = SpokenLanguagesSelection.summary(for: ["nl", "en", "de"], displayName: lookup)
        #expect(three.contains("NL") && three.contains("EN") && three.contains("DE"))

        let four = SpokenLanguagesSelection.summary(for: ["nl", "en", "de", "fr"], displayName: lookup)
        #expect(four.contains("NL"))
        #expect(four.contains("EN"))
        #expect(four.contains("+2"))
    }

    @Test @MainActor func spokenLanguagesControlIsIndexedUnderDictation() {
        let entry = SettingsView.searchIndex.first { $0.label == "Languages you speak" }
        #expect(entry?.tab == .dictation)
    }
}
