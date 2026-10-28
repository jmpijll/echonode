@testable import EchoNode
import Foundation
import Testing
import WhisperKit

/// Records what `prepare` asks of its downloader and loader.
private actor CallLog {
    private(set) var downloads = 0
    private(set) var loadedFolders: [URL] = []

    func recordDownload() {
        downloads += 1
    }

    func recordLoad(_ folder: URL) {
        loadedFolders.append(folder)
    }
}

private struct LoadFailure: Error {}

/// A downloader that must never run: stands in for a Mac with no network.
private struct OfflineError: Error {}

/// A temporary stand-in for `ModelStorage`'s models directory.
private nonisolated struct ModelsDirectory {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "whisper-models-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )

    var variantFolder: URL {
        url.appending(
            path: "models/argmaxinc/whisperkit-coreml/openai_whisper-\(WhisperKitTranscriptionEngine.modelVariant)",
            directoryHint: .isDirectory
        )
    }

    /// Lays out the files `WhisperKit.download` leaves behind, minus `missing`.
    func installModel(missing: Set<String> = []) throws {
        for model in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            for file in ["coremldata.bin", "model.mil", "weights/weight.bin"] where !missing.contains("\(model)/\(file)") {
                let path = variantFolder.appending(path: "\(model).mlmodelc/\(file)")
                try FileManager.default.createDirectory(
                    at: path.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try Data("x".utf8).write(to: path)
            }
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

struct WhisperKitReloadTests {
    /// `loadError`, when set, is thrown by every load.
    private func makeEngine(
        models: ModelsDirectory,
        log: CallLog,
        downloadedFolder: URL? = nil,
        offline: Bool = false,
        downloadError: (any Error)? = nil,
        loadError: (any Error)? = nil,
        tokenizerError: (any Error)? = nil
    ) -> WhisperKitTranscriptionEngine {
        WhisperKitTranscriptionEngine(
            modelsDirectory: models.url,
            download: { _ in
                await log.recordDownload()
                if offline {
                    throw OfflineError()
                }
                if let downloadError {
                    throw downloadError
                }
                return downloadedFolder ?? models.variantFolder
            },
            load: { folder in
                await log.recordLoad(folder)
                if let loadError {
                    throw loadError
                }
                return try await WhisperKit(WhisperKitConfig(
                    modelFolder: folder.path, verbose: false, logLevel: .none, load: false, download: false
                ))
            },
            prepareTokenizer: { _ in
                if let tokenizerError {
                    throw tokenizerError
                }
            }
        )
    }

    @Test func aFreshEngineLoadsAModelOnDiskWithoutDownloading() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, offline: true)

        try await engine.prepare { _ in }

        #expect(await log.downloads == 0)
        #expect(await log.loadedFolders == [models.variantFolder])
        #expect(await engine.isReady)
        #expect(await engine.modelDirectory == models.variantFolder)
    }

    @Test func aFreshEngineDownloadsWhenNothingIsOnDisk() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log)

        try await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await log.loadedFolders == [models.variantFolder])
    }

    @Test(arguments: [
        "AudioEncoder/weights/weight.bin",
        "TextDecoder/model.mil",
        "MelSpectrogram/coremldata.bin"
    ])
    func aPartialFolderIsDownloadedAgain(missingFile: String) async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel(missing: [missingFile])
        let log = CallLog()
        let engine = makeEngine(models: models, log: log)

        try await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await engine.isReady)
    }

    @Test func aFailingLoadOfACompleteFolderIsRethrownWithoutDownloading() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, loadError: LoadFailure())

        await #expect(throws: LoadFailure.self) { try await engine.prepare { _ in } }

        #expect(await log.downloads == 0)
        #expect(await log.loadedFolders == [models.variantFolder])
        #expect(await !engine.isReady)
        // The folder stays known so "Remove Download" can still delete it.
        #expect(await engine.modelDirectory == models.variantFolder)
    }

    @Test func aCancellationDuringLoadPropagatesWithoutDownloading() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, loadError: CancellationError())

        await #expect(throws: CancellationError.self) { try await engine.prepare { _ in } }

        #expect(await log.downloads == 0)
    }

    @Test func aCancelledPrepareDoesNotStartADownload() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log)

        let task = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            try await engine.prepare { _ in }
        }
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await log.downloads == 0)
    }

    @Test func reloadAfterUnloadDoesNotTouchTheNetwork() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log)
        // The first prepare downloads (nothing on disk yet) and lays the files down.
        _ = try? await engine.prepare { _ in }
        try models.installModel()
        await engine.unload()

        try await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await log.loadedFolders.count == 2)
        #expect(await engine.isReady)
    }

    @Test func aFolderRemovedAfterLoadingIsDownloadedAgain() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()
        let log = CallLog()
        let engine = makeEngine(models: models, log: log)
        try await engine.prepare { _ in }
        await engine.unload()
        try FileManager.default.removeItem(at: models.variantFolder)

        try await engine.prepare { _ in }

        #expect(await log.downloads == 1)
    }

    @Test func aFailedLoadAfterDownloadingStillReportsTheFolderForRemoval() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, loadError: LoadFailure())

        await #expect(throws: LoadFailure.self) { try await engine.prepare { _ in } }

        #expect(await engine.modelDirectory == models.variantFolder)
    }

    @Test func removeDownloadClearsAPartialFolderFromAFreshLaunch() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel(missing: ["AudioEncoder/weights/weight.bin"])
        let engine = makeEngine(models: models, log: CallLog())
        #expect(await engine.hasModelFilesOnDisk)

        try await engine.removeDownload(knownDirectory: nil)

        #expect(!FileManager.default.fileExists(atPath: models.variantFolder.path))
        #expect(await !engine.hasModelFilesOnDisk)
    }

    @Test func removeDownloadNeverDeletesOutsideTheModelsDirectory() async throws {
        let models = ModelsDirectory()
        let outside = ModelsDirectory()
        defer {
            models.remove()
            outside.remove()
        }
        // `whisperkit-coreml` inside Models is a symlink to a repo folder elsewhere.
        try outside.installModel()
        let repository = models.variantFolder.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: repository.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: repository, withDestinationURL: outside.variantFolder.deletingLastPathComponent()
        )
        let engine = makeEngine(models: models, log: CallLog())

        try await engine.removeDownload(knownDirectory: nil)

        #expect(FileManager.default.fileExists(atPath: outside.variantFolder.path))
        #expect(await !engine.hasModelFilesOnDisk)
    }

    @Test func deletableRequiresAFolderStrictlyInsideTheRoot() throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()

        #expect(WhisperModelFolder.deletable(models.variantFolder, under: models.url) != nil)
        #expect(WhisperModelFolder.deletable(models.url, under: models.url) == nil)
        #expect(WhisperModelFolder.deletable(FileManager.default.temporaryDirectory, under: models.url) == nil)
    }

    @Test func anOpaqueDownloadErrorWithPartialFilesClassifiesAsADownloadFailure() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel(missing: ["AudioEncoder/weights/weight.bin"])
        let engine = makeEngine(models: models, log: CallLog(), downloadError: LoadFailure())
        let hadModelOnDisk = await engine.hasModelFilesOnDisk

        do {
            try await engine.prepare { _ in }
            Issue.record("expected prepare to throw")
        } catch {
            #expect(hadModelOnDisk)
            #expect(PrepareFailure(error: error, hadModelOnDisk: hadModelOnDisk) == .download)
        }
    }

    @Test(arguments: [true, false])
    func aTokenizerFetchFailureIsClassifiedAsADownloadFailure(cachedWeights: Bool) async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        if cachedWeights {
            try models.installModel()
        }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, tokenizerError: OfflineError())
        let hadModelOnDisk = await engine.hasModelFilesOnDisk

        do {
            try await engine.prepare { _ in }
            Issue.record("expected tokenizer preparation to throw")
        } catch {
            #expect(error is ModelDownloadFailed)
            #expect((error as? ModelDownloadFailed)?.underlying is OfflineError)
            #expect(PrepareFailure(error: error, hadModelOnDisk: hadModelOnDisk) == .download)
        }
        #expect(hadModelOnDisk == cachedWeights)
        #expect(await log.downloads == (cachedWeights ? 0 : 1))
        #expect(await log.loadedFolders.isEmpty)
        #expect(await !engine.isReady)
    }

    @Test(arguments: [true, false])
    func aCancellationFromTokenizerPreparationPropagatesUnwrapped(cachedWeights: Bool) async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        if cachedWeights {
            try models.installModel()
        }
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, tokenizerError: CancellationError())

        await #expect(throws: CancellationError.self) { try await engine.prepare { _ in } }

        #expect(await log.loadedFolders.isEmpty)
        #expect(await !engine.isReady)
    }

    @Test func aCancellationFromTheDownloaderPropagatesUnwrapped() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        let engine = makeEngine(models: models, log: CallLog(), downloadError: CancellationError())

        await #expect(throws: CancellationError.self) { try await engine.prepare { _ in } }
    }
}

extension WhisperKitReloadTests {
    @Test(arguments: [true, false])
    func anOpaqueHubErrorFromACancelledTaskRemainsCancellation(duringDownload: Bool) async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        if !duringDownload {
            try models.installModel()
        }
        let log = CallLog()
        let engine = WhisperKitTranscriptionEngine(
            modelsDirectory: models.url,
            download: { _ in
                if duringDownload {
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw OfflineError()
                }
                return models.variantFolder
            },
            load: { folder in
                await log.recordLoad(folder)
                throw LoadFailure()
            },
            prepareTokenizer: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw OfflineError()
            }
        )
        let task = Task { try await engine.prepare { _ in } }

        await #expect(throws: CancellationError.self) { try await task.value }

        #expect(await log.loadedFolders.isEmpty)
        #expect(await !engine.isReady)
    }
}
