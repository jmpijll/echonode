import Darwin
@testable import EchoNode
import Foundation
import Testing

struct WhisperTokenizerStorageTests {
    private func withDirectories(_ body: (URL, URL, WhisperTokenizerStorage) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "whisper-tokenizer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let models = home.appending(path: "Library/Application Support/EchoNode/Models")
        try body(home, WhisperTokenizerStorage.legacyDirectory(home: home), WhisperTokenizerStorage(modelsDirectory: models))
    }

    private func install(in directory: URL, contents: String = "tokenizer") throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in WhisperTokenizerStorage.requiredFiles {
            try Data(contents.utf8).write(to: directory.appending(path: name))
        }
    }

    @Test func tokenizerAndHubRepositoryResolveUnderModelsNotDocuments() throws {
        try withDirectories { home, _, storage in
            #expect(storage.downloadBase.path.hasPrefix(storage.modelsDirectory.path + "/"))
            #expect(storage.repositoryDirectory.path.hasPrefix(storage.downloadBase.path + "/"))
            #expect(!storage.repositoryDirectory.path.hasPrefix(home.appending(path: "Documents").path + "/"))
            #expect(storage.repositoryDirectory.lastPathComponent == "whisper-large-v3")
        }
    }

    @Test func migrationCopiesCompleteMaterializedFilesAndLeavesSourceUntouched() throws {
        try withDirectories { _, legacy, storage in
            try install(in: legacy)
            #expect(try storage.migrate(from: legacy))
            #expect(storage.isComplete)
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: legacy.appending(path: name)) == Data("tokenizer".utf8))
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("tokenizer".utf8))
            }
            try install(in: legacy, contents: "changed")
            #expect(try !storage.migrate(from: legacy))
            #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: "tokenizer.json")) == Data("tokenizer".utf8))
        }
    }

    @Test(arguments: WhisperTokenizerStorage.requiredFiles)
    func migrationSkipsEntireTokenizerWhenAnyFileIsNotMaterialized(placeholder: String) throws {
        try withDirectories { _, legacy, storage in
            try install(in: legacy)
            #expect(try !storage.migrate(from: legacy) { $0.lastPathComponent != placeholder })
            #expect(!FileManager.default.fileExists(atPath: storage.downloadBase.path))
            #expect(FileManager.default.fileExists(atPath: legacy.appending(path: placeholder).path))
        }
    }

    @Test func metadataRejectsDatalessAndNotDownloadedItems() {
        #expect(!WhisperTokenizerStorage.hasLocalContents(isUbiquitous: false, status: nil, flags: UInt32(SF_DATALESS)))
        #expect(!WhisperTokenizerStorage.hasLocalContents(isUbiquitous: true, status: .notDownloaded, flags: 0))
        #expect(!WhisperTokenizerStorage.hasLocalContents(isUbiquitous: true, status: nil, flags: 0))
        #expect(WhisperTokenizerStorage.hasLocalContents(isUbiquitous: true, status: .downloaded, flags: 0))
        #expect(WhisperTokenizerStorage.hasLocalContents(isUbiquitous: true, status: .current, flags: 0))
        #expect(WhisperTokenizerStorage.hasLocalContents(isUbiquitous: false, status: nil, flags: 0))
    }

    @Test func missingFilesAndSymlinkFilesAreNotMigrated() throws {
        try withDirectories { home, legacy, storage in
            #expect(try !storage.migrate(from: legacy))
            try install(in: legacy)
            let file = legacy.appending(path: "tokenizer.json")
            let target = home.appending(path: "target.json")
            try FileManager.default.moveItem(at: file, to: target)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
            #expect(!WhisperTokenizerStorage.isMaterialized(file))
            #expect(try !storage.migrate(from: legacy))
            #expect(!storage.isComplete)
        }
    }

    @Test func removeDownloadClearsTokenizerEvenWithoutModelWeights() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let models = home.appending(path: "Models")
        let storage = WhisperTokenizerStorage(modelsDirectory: models)
        try install(in: storage.repositoryDirectory)
        let legacy = WhisperTokenizerStorage.legacyDirectory(home: home)
        try install(in: legacy)
        let engine = WhisperKitTranscriptionEngine(modelsDirectory: models, legacyTokenizerDirectory: legacy)

        try await engine.removeDownload(knownDirectory: nil)

        #expect(!FileManager.default.fileExists(atPath: storage.downloadBase.path))
        #expect(FileManager.default.fileExists(atPath: legacy.appending(path: "tokenizer.json").path))
    }

    @Test func removalDoesNotFollowASymlinkOutsideModels() throws {
        try withDirectories { home, legacy, storage in
            try install(in: legacy)
            try FileManager.default.createDirectory(at: storage.modelsDirectory, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: storage.downloadBase, withDestinationURL: home.appending(path: "Documents"))
            try storage.remove()
            #expect(FileManager.default.fileExists(atPath: legacy.appending(path: "tokenizer.json").path))
        }
    }
}
