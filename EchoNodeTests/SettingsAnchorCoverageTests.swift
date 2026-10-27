@testable import EchoNode
import Foundation
import Testing

@MainActor
struct SettingsAnchorCoverageTests {
    @Test func everySearchEntryHasAnAnchorInItsPane() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let settingsDirectory = root.appendingPathComponent("EchoNode/UI/Settings")
        let files = try FileManager.default.contentsOfDirectory(at: settingsDirectory, includingPropertiesForKeys: nil)
        let pattern = try NSRegularExpression(pattern: #"\.settingsAnchor\(\.(\w+),\s*"([^"]+)"\)"#)
        var anchors = Set<SettingsAnchor>()
        for file in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            for match in pattern.matches(in: source, range: range) {
                guard let tabRange = Range(match.range(at: 1), in: source),
                      let labelRange = Range(match.range(at: 2), in: source),
                      let tab = SettingsTab(rawValue: String(source[tabRange])) else { continue }
                anchors.insert(SettingsAnchor(tab: tab, label: String(source[labelRange])))
            }
        }
        let missing = SettingsView.searchIndex
            .map { SettingsAnchor(tab: $0.tab, label: $0.label) }
            .filter { !anchors.contains($0) }
        #expect(missing.isEmpty, "Missing settings anchors: \(missing)")
    }

    @Test func emptyCoachStillHasAVisibleWordsDestination() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("EchoNode/UI/Settings/LibraryInsightsViews.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.contains("Text(\"No corrections yet\")"))
        #expect(!source.contains("EmptyView().settingsAnchor"))
        #expect(source.contains(".settingsAnchor(.library, \"Words you correct most\")"))
    }
}
