@testable import EchoNode
import Foundation
import Testing
import WhisperKit

/// Records what `prepare` asks of its downloader and loader. The loader always
/// fails, which leaves the engine in the state `unload()` produces: a known
/// model folder and nothing loaded.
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

struct WhisperKitReloadTests {
    private func makeEngine(folder: URL, log: CallLog) -> WhisperKitTranscriptionEngine {
        WhisperKitTranscriptionEngine(
            download: { _ in
                await log.recordDownload()
                return folder
            },
            load: { folder in
                await log.recordLoad(folder)
                throw LoadFailure()
            }
        )
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "whisper-reload-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func prepareDownloadsOnlyWhenNoLocalFolderIsKnown() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = CallLog()
        let engine = makeEngine(folder: folder, log: log)

        _ = try? await engine.prepare { _ in }
        _ = try? await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await log.loadedFolders == [folder, folder])
        #expect(await engine.modelDirectory == folder)
    }

    @Test func reloadAfterUnloadDoesNotTouchTheNetwork() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = CallLog()
        let engine = makeEngine(folder: folder, log: log)
        _ = try? await engine.prepare { _ in }

        await engine.unload()
        _ = try? await engine.prepare { _ in }

        #expect(await log.downloads == 1)
        #expect(await log.loadedFolders.count == 2)
        #expect(await engine.modelDirectory == folder)
    }

    @Test func aMissingFolderIsDownloadedAgain() async throws {
        let folder = try makeFolder()
        let log = CallLog()
        let engine = makeEngine(folder: folder, log: log)
        _ = try? await engine.prepare { _ in }
        try FileManager.default.removeItem(at: folder)

        _ = try? await engine.prepare { _ in }

        #expect(await log.downloads == 2)
    }
}
