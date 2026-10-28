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
        var unknownTabs: [String] = []
        for file in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            for match in pattern.matches(in: source, range: range) {
                guard let tabRange = Range(match.range(at: 1), in: source),
                      let labelRange = Range(match.range(at: 2), in: source) else { continue }
                guard let tab = SettingsTab(rawValue: String(source[tabRange])) else {
                    unknownTabs.append("\(file.lastPathComponent): .\(source[tabRange]) \"\(source[labelRange])\"")
                    continue
                }
                anchors.insert(SettingsAnchor(tab: tab, label: String(source[labelRange])))
            }
        }
        #expect(unknownTabs.isEmpty, "Anchors in a pane that no longer exists: \(unknownTabs)")
        let missing = SettingsView.searchIndex
            .map { SettingsAnchor(tab: $0.tab, label: $0.label) }
            .filter { !anchors.contains($0) }
        #expect(missing.isEmpty, "Missing settings anchors: \(missing)")
    }

    @Test func thePanesAreInSidebarOrderAndEveryIndexedItemLivesInOne() {
        #expect(SettingsTab.allCases == [.general, .dictation, .cleanup, .words, .apps, .library])
        let panes = Set(SettingsTab.allCases)
        #expect(SettingsView.searchIndex.allSatisfy { panes.contains($0.tab) })
    }

    @Test func movedControlsAreIndexedInTheirNewPane() {
        func tab(of label: String) -> SettingsTab? {
            SettingsView.searchIndex.first { $0.label == label }?.tab
        }
        #expect(tab(of: "Translate dictation to another language") == .dictation)
        #expect(tab(of: "Only transcribe my voice") == .dictation)
        #expect(tab(of: "Show experimental Speech Engines") == .dictation)
        #expect(tab(of: "Uncertain words") == .dictation)
        #expect(tab(of: "Standing Instruction") == .cleanup)
        #expect(tab(of: "Saved Transforms") == .cleanup)
        #expect(tab(of: "Voice Snippets") == .words)
        #expect(tab(of: "Saved Terms") == .words)
        #expect(!SettingsView.searchIndex.contains { $0.label == "Advanced" })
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
