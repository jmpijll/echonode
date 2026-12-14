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
}
