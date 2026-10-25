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
    /// `loadFailures` is how many loads fail before the next one succeeds.
    private func makeEngine(
        models: ModelsDirectory,
        log: CallLog,
        downloadedFolder: URL? = nil,
        offline: Bool = false,
        loadFailures: Int = 0
    ) -> WhisperKitTranscriptionEngine {
        let remainingFailures = FailureCounter(loadFailures)
        return WhisperKitTranscriptionEngine(
            modelsDirectory: models.url,
            download: { _ in
                await log.recordDownload()
                if offline {
                    throw OfflineError()
                }
                return downloadedFolder ?? models.variantFolder
            },
            load: { folder in
                await log.recordLoad(folder)
                if await remainingFailures.consume() {
                    throw LoadFailure()
                }
                return try await WhisperKit(WhisperKitConfig(
                    modelFolder: folder.path, verbose: false, logLevel: .none, load: false, download: false
                ))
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

    @Test func aFolderThatFailsToLoadIsDownloadedAgain() async throws {
        let models = ModelsDirectory()
        defer { models.remove() }
        try models.installModel()
        let log = CallLog()
        let engine = makeEngine(models: models, log: log, loadFailures: 1)

        try await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await log.loadedFolders.count == 2)
        #expect(await engine.isReady)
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
        let engine = makeEngine(models: models, log: log, loadFailures: 1)

        await #expect(throws: LoadFailure.self) { try await engine.prepare { _ in } }

        #expect(await engine.modelDirectory == models.variantFolder)
    }
}

/// Hands out `count` failures, then none.
private actor FailureCounter {
    private var remaining: Int

    init(_ count: Int) {
        remaining = count
    }

    func consume() -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}
