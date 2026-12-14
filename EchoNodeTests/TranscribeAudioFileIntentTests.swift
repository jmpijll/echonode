import AppIntents
@testable import EchoNode
import Foundation
import Testing
import UniformTypeIdentifiers

struct TranscribeAudioFileIntentTests {
    private func inMemoryFile() -> IntentFile {
        IntentFile(data: Data(repeating: 1, count: 64), filename: "voice memo.m4a", type: .mpeg4Audio)
    }

    @Test func inMemoryInputIsMaterializedInTheTempDirectoryKeepingItsExtension() throws {
        let file = inMemoryFile()

        let url = try TranscribeAudioFileIntent.resolvedFileURL(for: file)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(url.deletingLastPathComponent() == FileManager.default.temporaryDirectory)
        #expect(url.pathExtension == "m4a")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func cleanupRemovesTheMaterializedTempFile() throws {
        let file = inMemoryFile()
        let url = try TranscribeAudioFileIntent.resolvedFileURL(for: file)

        TranscribeAudioFileIntent.cleanUpIfTemporary(url, original: file)

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func cleanupNeverTouchesAFileThatIsNotATempCopy() throws {
        let directory = try GeneratedAudioFile.makeDirectory()
        let url = directory.appending(path: "mine.m4a", directoryHint: .notDirectory)
        try Data(repeating: 1, count: 8).write(to: url)
        let file = IntentFile(fileURL: url)

        TranscribeAudioFileIntent.cleanUpIfTemporary(url, original: file)

        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func stringCatalogHasValidJSONAndBothEnglishAndDutchForEveryEntry() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let catalogURL = root.appendingPathComponent("EchoNode/Resources/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])

        for key in [
            "Audio File",
            "Dictation for this site",
            "Disabled",
            "Enabled",
            "EchoNode isn't ready yet — try again in a moment.",
            "EchoNode's Speech Engine is still downloading — try again once it's ready."
        ] {
            #expect(strings[key] != nil, "Missing catalog key: \(key)")
        }
        #expect(strings["Disable dictation for this site"] == nil)

        let incomplete = strings.compactMap { key, entry -> String? in
            guard let localizations = entry["localizations"] as? [String: Any],
                  localizations["en"] != nil,
                  localizations["nl"] != nil
            else { return key }
            return nil
        }
        #expect(incomplete.isEmpty, "Catalog entries missing en or nl: \(incomplete)")
    }
}
