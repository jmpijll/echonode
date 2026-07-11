@testable import EchoNode
import Testing

struct InsertionStrategySelectorTests {
    @Test func unknownAppTriesAccessibilityFirst() {
        #expect(InsertionStrategySelector.strategies(forBundleID: "com.apple.TextEdit") == [.accessibility, .clipboardPaste])
    }

    @Test func nilBundleIDTriesAccessibilityFirst() {
        #expect(InsertionStrategySelector.strategies(forBundleID: nil) == [.accessibility, .clipboardPaste])
    }

    @Test func pasteOnlyAppsSkipAccessibility() {
        // The real table is empty in v1; inject one to verify the
        // table-driven branch itself works once entries are added.
        let strategies = InsertionStrategySelector.strategies(
            forBundleID: "com.quirky.app",
            pasteOnlyBundleIDs: ["com.quirky.app"]
        )
        #expect(strategies == [.clipboardPaste])
    }

    @Test func appsNotInThePasteOnlyTableStillGetBoth() {
        let strategies = InsertionStrategySelector.strategies(
            forBundleID: "com.apple.TextEdit",
            pasteOnlyBundleIDs: ["com.quirky.app"]
        )
        #expect(strategies == [.accessibility, .clipboardPaste])
    }
}
