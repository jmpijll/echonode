import Darwin
@testable import EchoNode
import Foundation
import Testing
import WhisperKit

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

    @Test(arguments: [1, 2])
    func interruptedMigrationNeverPublishesMixedFiles(failingMove: Int) throws {
        try withDirectories { _, legacy, storage in
            try install(in: legacy, contents: "new")
            try install(in: storage.repositoryDirectory, contents: "old")
            try FileManager.default.removeItem(at: storage.repositoryDirectory.appending(path: "tokenizer.json"))
            var moves = 0

            #expect(throws: CocoaError.self) {
                try storage.migrate(from: legacy, moveItem: { source, destination in
                    moves += 1
                    #expect(!storage.isComplete)
                    if moves == failingMove {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    try FileManager.default.moveItem(at: source, to: destination)
                })
            }

            #expect(!storage.isComplete)
            #expect(!FileManager.default.fileExists(atPath: storage.repositoryDirectory.appending(path: "tokenizer.json").path))
            for name in ["tokenizer_config.json", "config.json"] {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("old".utf8))
            }
            #expect(try storage.migrate(from: legacy))
            #expect(storage.isComplete)
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("new".utf8))
                #expect(try Data(contentsOf: legacy.appending(path: name)) == Data("new".utf8))
            }
        }
    }

    @Test(arguments: [".previous-tokenizer-crash", ".tokenizer-crash"])
    func recoveryPublishesACompleteLeftoverWhenLiveIsMissing(name: String) throws {
        try withDirectories { _, _, storage in
            let leftover = storage.repositoryDirectory.deletingLastPathComponent().appending(path: name)
            try install(in: leftover, contents: "recovered")

            try storage.recoverInterruptedMigration()

            #expect(storage.isComplete)
            #expect(!FileManager.default.fileExists(atPath: leftover.path))
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("recovered".utf8))
            }
        }
    }

    @Test func recoveryPrefersBackupOverStagingAndReplacesIncompleteLive() throws {
        try withDirectories { _, _, storage in
            let parent = storage.repositoryDirectory.deletingLastPathComponent()
            let backup = parent.appending(path: ".previous-tokenizer-crash")
            let staged = parent.appending(path: ".tokenizer-crash")
            try install(in: backup, contents: "backup")
            try install(in: staged, contents: "staged")
            try install(in: storage.repositoryDirectory, contents: "partial")
            try FileManager.default.removeItem(at: storage.repositoryDirectory.appending(path: "config.json"))

            try storage.recoverInterruptedMigration()

            #expect(storage.isComplete)
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("backup".utf8))
            }
            #expect(!FileManager.default.fileExists(atPath: backup.path))
            #expect(!FileManager.default.fileExists(atPath: staged.path))
        }
    }

    @Test func migrationCleansLeftoversAndKeepsCompleteLive() throws {
        try withDirectories { _, legacy, storage in
            let parent = storage.repositoryDirectory.deletingLastPathComponent()
            let backup = parent.appending(path: ".previous-tokenizer-crash")
            let staged = parent.appending(path: ".tokenizer-crash")
            try install(in: backup, contents: "backup")
            try install(in: staged, contents: "staged")
            try install(in: storage.repositoryDirectory, contents: "live")

            #expect(try !storage.migrate(from: legacy))

            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("live".utf8))
            }
            #expect(!FileManager.default.fileExists(atPath: backup.path))
            #expect(!FileManager.default.fileExists(atPath: staged.path))
        }
    }

    @Test func prepareRecoversACompleteLocalTokenizerWithoutLegacyOrFetch() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let storage = WhisperTokenizerStorage(modelsDirectory: home.appending(path: "Models"))
        let staged = storage.repositoryDirectory.deletingLastPathComponent().appending(path: ".tokenizer-crash")
        try install(in: staged, contents: "staged")

        try await storage.prepare(legacyDirectory: nil) { _ in }

        #expect(storage.isComplete)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    @Test func recoveryAndCleanupNeverFollowLeftoversOutsideModels() throws {
        try withDirectories { home, _, storage in
            let outside = home.appending(path: ".tokenizer-outside")
            try install(in: outside)
            let parent = storage.repositoryDirectory.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let link = parent.appending(path: ".tokenizer-link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

            try storage.recoverInterruptedMigration()

            #expect(!storage.isComplete)
            #expect(!FileManager.default.fileExists(atPath: link.path))
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(FileManager.default.fileExists(atPath: outside.appending(path: name).path))
            }
        }
    }

    @Test(arguments: WhisperTokenizerStorage.requiredFiles)
    func migrationSkipsEntireTokenizerWhenAnyFileIsNotMaterialized(placeholder: String) throws {
        try withDirectories { _, legacy, storage in
            try install(in: legacy)
            #expect(try !storage.migrate(from: legacy, isMaterialized: { $0.lastPathComponent != placeholder }))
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

    @Test func preparingCachedWeightsMigratesTokenizerBeforeLoading() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let models = home.appending(path: "Models")
        let storage = WhisperTokenizerStorage(modelsDirectory: models)
        let legacy = WhisperTokenizerStorage.legacyDirectory(home: home)
        try install(in: legacy)
        let weights = models.appending(
            path: "models/argmaxinc/whisperkit-coreml/openai_whisper-\(WhisperKitTranscriptionEngine.modelVariant)"
        )
        for model in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            for name in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
                let file = weights.appending(path: "\(model).mlmodelc/\(name)")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: file)
            }
        }
        let engine = WhisperKitTranscriptionEngine(
            modelsDirectory: models,
            download: { _ in
                Issue.record("Cached weights must not download")
                throw CancellationError()
            },
            load: { folder in
                #expect(folder.path == weights.path)
                #expect(storage.isComplete)
                return try await WhisperKit(WhisperKitConfig(
                    modelFolder: folder.path, tokenizerFolder: storage.downloadBase,
                    verbose: false, logLevel: .none, load: false, download: false
                ))
            },
            legacyTokenizerDirectory: legacy
        )

        try await engine.prepare { _ in }
        #expect(await engine.isReady)
        // Once migrated, a later prepare must not inspect the legacy cache.
        try await storage.prepare(legacyDirectory: nil) { _ in }
        #expect(FileManager.default.fileExists(atPath: legacy.appending(path: "tokenizer.json").path))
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

extension WhisperTokenizerStorageTests {
    @Test(arguments: [false, true])
    func cleanupPreservesTheSymlinkedLiveTokenizerAndItsAncestors(nested: Bool) throws {
        try withDirectories { _, _, storage in
            let parent = storage.repositoryDirectory.deletingLastPathComponent()
            let leftover = parent.appending(path: ".tokenizer-live")
            let target = nested ? leftover.appending(path: "current") : leftover
            try install(in: target, contents: "live")
            try FileManager.default.createSymbolicLink(at: storage.repositoryDirectory, withDestinationURL: target)

            try storage.recoverInterruptedMigration()

            #expect(storage.isComplete)
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: storage.repositoryDirectory.appending(path: name)) == Data("live".utf8))
            }
            #expect(FileManager.default.fileExists(atPath: leftover.path))
        }
    }

    @Test func cleanupRemovesASymlinkedLeftoverWithoutRemovingItsTarget() throws {
        try withDirectories { _, _, storage in
            try install(in: storage.repositoryDirectory, contents: "live")
            let target = storage.modelsDirectory.appending(path: "unrelated-tokenizer")
            try install(in: target, contents: "unrelated")
            let link = storage.repositoryDirectory.deletingLastPathComponent().appending(path: ".tokenizer-link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            try storage.recoverInterruptedMigration()

            #expect(storage.isComplete)
            #expect(!FileManager.default.fileExists(atPath: link.path))
            for name in WhisperTokenizerStorage.requiredFiles {
                #expect(try Data(contentsOf: target.appending(path: name)) == Data("unrelated".utf8))
            }
        }
    }
}
