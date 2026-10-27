@testable import EchoNode
import Testing

struct AppsListModelTests {
    private func entries(_ names: [String: String]) -> [AppListEntry] {
        AppsListModel.entries(bundleIDs: Array(names.keys)) { names[$0] ?? $0 }
    }

    @Test func entriesSortByDisplayNameNotBundleID() {
        let sorted = entries([
            "com.apple.mail": "Mail",
            "com.apple.dt.Xcode": "Xcode",
            "com.apple.Notes": "Notes",
            "com.apple.MobileSMS": "Messages"
        ])

        #expect(sorted.map(\.name) == ["Mail", "Messages", "Notes", "Xcode"])
    }

    @Test func sortingIgnoresCaseAndReadsNumbersAsNumbers() {
        let sorted = entries(["a": "zed", "b": "Alpha", "c": "Editor 10", "d": "editor 2"])

        #expect(sorted.map(\.name) == ["Alpha", "editor 2", "Editor 10", "zed"])
    }

    @Test func sameNamedAppsKeepAStableOrderByBundleID() {
        let sorted = entries(["com.b.app": "App", "com.a.app": "App"])

        #expect(sorted.map(\.bundleID) == ["com.a.app", "com.b.app"])
    }

    @Test func aStillExistingSelectionIsKept() {
        let list = entries(["a": "Alpha", "b": "Beta"])

        #expect(AppsListModel.resolved(.app("b"), in: list) == .app("b"))
        #expect(AppsListModel.resolved(.toneDefaults, in: list) == .toneDefaults)
    }

    @Test func noOrStaleSelectionFallsBackToTheFirstApp() {
        let list = entries(["a": "Alpha", "b": "Beta"])

        #expect(AppsListModel.resolved(nil, in: list) == .app("a"))
        #expect(AppsListModel.resolved(.app("gone"), in: list) == .app("a"))
    }

    @Test func withoutAppsThereIsNothingToSelectExceptTheToneRow() {
        #expect(AppsListModel.resolved(nil, in: []) == nil)
        #expect(AppsListModel.resolved(.app("a"), in: []) == nil)
        #expect(AppsListModel.resolved(.toneDefaults, in: []) == .toneDefaults)
    }

    @Test func removingAnAppSelectsTheOneThatTakesItsPlace() {
        let list = entries(["a": "Alpha", "b": "Beta", "c": "Gamma"])

        #expect(AppsListModel.selection(afterRemoving: "b", from: list) == .app("c"))
        #expect(AppsListModel.selection(afterRemoving: "a", from: list) == .app("b"))
    }

    @Test func removingTheLastAppSelectsTheOneBeforeIt() {
        let list = entries(["a": "Alpha", "b": "Beta", "c": "Gamma"])

        #expect(AppsListModel.selection(afterRemoving: "c", from: list) == .app("b"))
    }

    @Test func removingTheOnlyAppLeavesNothingSelected() {
        #expect(AppsListModel.selection(afterRemoving: "a", from: entries(["a": "Alpha"])) == nil)
    }

    @Test func removingAnAppThatIsNotListedKeepsTheDefaultSelection() {
        let list = entries(["a": "Alpha", "b": "Beta"])

        #expect(AppsListModel.selection(afterRemoving: "gone", from: list) == .app("a"))
    }

    @Test func siteRuleSearchChoosesOneStableDestination() {
        #expect(SiteRulesRows.searchDestination(["z.example", "a.example", "m.example"]) == "a.example")
        #expect(SiteRulesRows.searchDestination(["m.example", "z.example", "a.example"]) == "a.example")
        #expect(SiteRulesRows.searchDestination([]) == nil)
    }
}
