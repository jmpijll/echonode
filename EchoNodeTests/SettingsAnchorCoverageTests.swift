@testable import EchoNode
import Foundation
import Testing

@MainActor
struct SettingsAnchorCoverageTests {
    /// Anchors that intentionally have no `SettingsView.searchIndex` entry.
    /// Each one is a fallback destination: the real control's own label is
    /// indexed and jumped to, but when that control is hidden (no site URL
    /// yet, no other devices, no translated picker, no learned words, no
    /// Coach sample, a different hotkey kind) the row still has to be a
    /// scroll target. `App detail` is the shared target for the per-app rows
    /// search adds at query time; it is not a static index entry.
    private static let unindexedDestinations: Set<SettingsAnchor> = [
        SettingsAnchor(tab: .apps, label: "App detail"),
        SettingsAnchor(tab: .apps, label: "Site rule fallback"),
        SettingsAnchor(tab: .dictation, label: "Translation fallback"),
        SettingsAnchor(tab: .dictation, label: "Use a spare mouse button fallback"),
        SettingsAnchor(tab: .general, label: "Other devices fallback"),
        SettingsAnchor(tab: .library, label: "Insights fallback"),
        SettingsAnchor(tab: .words, label: "Learned words fallback")
    ]

    /// Every Swift file under the Settings directory, recursively, so a pane
    /// moved into its own subfolder is still scanned.
    private func settingsSourceFiles() throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let settingsDirectory = root.appendingPathComponent("EchoNode/UI/Settings")
        guard let enumerator = FileManager.default.enumerator(
            at: settingsDirectory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { throw CocoaError(.fileReadNoSuchFile) }
        var files: [URL] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            files.append(file)
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Every static `.settingsAnchor(.tab, "Label")` in the settings views,
    /// including both branches of a ternary. A dynamic label (the pending
    /// scroll request's own target) contributes no literal and is skipped.
    private func sourceAnchors() throws -> Set<SettingsAnchor> {
        let tabPattern = try NSRegularExpression(pattern: #"\.(\w+)\s*,"#)
        let labelPattern = try NSRegularExpression(pattern: #""([^"]*)""#)
        var anchors = Set<SettingsAnchor>()
        for file in try settingsSourceFiles() {
            let source = try String(contentsOf: file, encoding: .utf8)
            for argument in anchorArguments(in: source) {
                let full = NSRange(argument.startIndex..., in: argument)
                guard let tabMatch = tabPattern.firstMatch(in: argument, range: full),
                      let tabRange = Range(tabMatch.range(at: 1), in: argument),
                      let tab = SettingsTab(rawValue: String(argument[tabRange]))
                else { continue }
                for match in labelPattern.matches(in: argument, range: full) {
                    guard let labelRange = Range(match.range(at: 1), in: argument) else { continue }
                    anchors.insert(SettingsAnchor(tab: tab, label: String(argument[labelRange])))
                }
            }
        }
        return anchors
    }

    /// The text between each `.settingsAnchor(` and its matching `)`, so a
    /// multi-line or ternary argument is read whole. String literals inside
    /// the argument are skipped so a paren in one cannot end it early.
    private func anchorArguments(in source: String) -> [String] {
        let characters = Array(source)
        let needle = Array(".settingsAnchor(")
        var arguments: [String] = []
        var search = 0
        while search <= characters.count - needle.count {
            guard let start = (search ... characters.count - needle.count).first(where: {
                Array(characters[$0 ..< $0 + needle.count]) == needle
            }) else { break }
            var cursor = start + needle.count
            var depth = 1
            var inString = false
            while cursor < characters.count, depth > 0 {
                let character = characters[cursor]
                if inString {
                    if character == "\\" {
                        cursor += 1
                    } else if character == "\"" {
                        inString = false
                    }
                } else if character == "\"" {
                    inString = true
                } else if character == "(" {
                    depth += 1
                } else if character == ")" {
                    depth -= 1
                }
                cursor += 1
            }
            arguments.append(String(characters[(start + needle.count) ..< (cursor - 1)]))
            search = cursor
        }
        return arguments
    }

    @Test func everySearchEntryHasAnAnchorInItsPane() throws {
        let pattern = try NSRegularExpression(pattern: #"\.settingsAnchor\(\.(\w+),\s*"([^"]+)"\)"#)
        var anchors = Set<SettingsAnchor>()
        var unknownTabs: [String] = []
        for file in try settingsSourceFiles() {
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

    /// The other direction: a control that has an anchor but no search-index
    /// entry can never be found by sidebar search, which otherwise fails
    /// silently (AGENTS.md's per-commit rule).
    @Test func everyAnchorLiteralIsIndexedUnderItsPane() throws {
        let anchors = try sourceAnchors()
        let indexed = Set(SettingsView.searchIndex.map { SettingsAnchor(tab: $0.tab, label: $0.label) })
        let unindexed = anchors.subtracting(indexed).subtracting(Self.unindexedDestinations)
        let listed = unindexed
            .sorted { ($0.tab.rawValue, $0.label) < ($1.tab.rawValue, $1.label) }
            .map { "\($0.tab.rawValue)/\($0.label)" }
        #expect(
            unindexed.isEmpty,
            "Anchors with no search-index entry (add it to SettingsView.searchIndex under the same pane): \(listed)"
        )
        let stale = Self.unindexedDestinations.subtracting(anchors)
        #expect(
            stale.isEmpty,
            "Remove the stale fallback anchors from this test's allowlist: \(stale.map(\.label).sorted())"
        )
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
        #expect(tab(of: "Check my voice before inserting") == .dictation)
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
