@testable import EchoNode
import FluidAudio
import Foundation
import Testing

struct NemotronUnifiedTests {
    @Test func pickerLanguagesMapWithoutGuessing() {
        for language in DictationLanguage.selectable {
            let mapped = NemotronUnified.language(language.isoCode)
            if language.isoCode == nil || ["be", "bs", "sr"].contains(language.isoCode ?? "") {
                #expect(mapped == .auto)
            } else {
                #expect(mapped.rawValue == language.isoCode)
            }
        }
        #expect(NemotronUnified.language("unknown") == .auto)
        #expect(NemotronUnified.config(.nl).latencyMs == 1120)
    }

    @Test func autoPrimerKeepsTimingsOnTheRealAudioClock() {
        #expect(NemotronUnified.primerSampleCount(for: .auto) == 5600)
        #expect(NemotronUnified.primerSampleCount(for: .en) == 0)
        let input = [TokenTiming(token: " word", tokenId: 12, startTime: 0.55, endTime: 0.95, confidence: 0.42)]
        let shifted = NemotronUnified.audioTimings(input, language: .auto)
        #expect(abs(shifted[0].startTime - 0.2) < 0.00001)
        #expect(abs(shifted[0].endTime - 0.6) < 0.00001)
        #expect(shifted[0].token == input[0].token)
        #expect(shifted[0].confidence == input[0].confidence)
        #expect(NemotronUnified.audioTimings(input, language: .nl)[0].startTime == input[0].startTime)
        let padding = [TokenTiming(token: " ", tokenId: 2, startTime: 0.1, endTime: 0.2, confidence: 1)]
        #expect(NemotronUnified.audioTimings(padding, language: .auto)[0].startTime == 0)
    }

    @Test func cacheCompletenessRejectsAnInterruptedEncoderAndNeedsOnlyTheSelectedTier() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!NemotronUnified.isComplete(root))
        for name in NemotronUnified.requiredFiles {
            let files = name.hasSuffix(".mlmodelc") ? ["coremldata.bin", "model.mil", "weights/weight.bin"] : [""]
            for file in files {
                let path = file.isEmpty ? root.appendingPathComponent(name) : root.appendingPathComponent(name).appendingPathComponent(file)
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([1]).write(to: path)
            }
        }
        #expect(NemotronUnified.isComplete(root))
        let encoder = NemotronUnified.config(.auto).family.streamingEncoderFile(precision: .int8, contextSuffix: "70_7_7")
        try FileManager.default.removeItem(at: root.appending(path: encoder + "/weights/weight.bin"))
        #expect(!NemotronUnified.isComplete(root))
    }

    @Test(arguments: [false, true])
    func migrationDeletesOnlyTheExactFolderAfterSuccessfulPublication(ready: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = [NemotronModelMigration.legacyFolder, "nemotron-multilingual", "parakeet-ultra", "nemotron-labs-unified-asr"]
        for name in names {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try NemotronModelMigration.removeLegacy(in: root, newModelReady: ready)
        for name in names {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)
                == (name != NemotronModelMigration.legacyFolder || !ready))
        }
    }

    @Test func migrationUnlinksButNeverTraversesASymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("other-cache")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent(NemotronModelMigration.legacyFolder),
            withDestinationURL: target
        )
        try NemotronModelMigration.removeLegacy(in: root, newModelReady: true)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func removingAnInterruptedDownloadKeepsTheLegacyAndOtherModels() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let partial = root.appendingPathComponent(Repo.nemotronUnified.folderName)
        let legacy = root.appendingPathComponent(NemotronModelMigration.legacyFolder)
        let other = root.appendingPathComponent("parakeet-ultra")
        for directory in [partial, legacy, other] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let engine = NemotronStreamingEngine(modelsRoot: root)
        #expect(await engine.hasModelFilesOnDisk)
        try await engine.removeDownload(knownDirectory: other)
        #expect(await !engine.hasModelFilesOnDisk)
        #expect(await !engine.isReady)
        #expect(FileManager.default.fileExists(atPath: legacy.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func failedPreparationCanBeRetriedWithoutPublishingAHolder() async throws {
        let requests = PromptRequests()
        let engine = NemotronStreamingEngine(loadBackend: { language, _ in
            await requests.append(language)
            if await requests.values.count == 1 {
                throw PreparationFailure.injected
            }
            return StreamingUnifiedAsrManager(config: NemotronUnified.config(language))
        })
        await #expect(throws: PreparationFailure.self) { try await engine.prepare { _ in } }
        #expect(await !engine.isReady)
        try await engine.prepare { _ in }
        #expect(await engine.isReady)
        await engine.unload()
        #expect(await !engine.isReady)
    }

    @Test func aLanguageChangeRebuildsOnceAndReusesFiles() async throws {
        let requests = PromptRequests()
        let engine = NemotronStreamingEngine(loadBackend: { language, _ in
            await requests.append(language)
            return StreamingUnifiedAsrManager(config: NemotronUnified.config(language))
        })
        try await engine.prepare { _ in }
        try await engine.beginSession(language: .init(isoCode: "nl"))
        try await engine.beginSession(language: .init(isoCode: "nl"))
        try await engine.beginSession(language: .init(isoCode: "sr"))
        #expect(await requests.values == [.auto, .nl, .auto])
        await engine.unload()
        #expect(await !engine.isReady)
    }
}

private actor PromptRequests {
    private(set) var values: [NemotronUnifiedLanguage] = []
    func append(_ language: NemotronUnifiedLanguage) {
        values.append(language)
    }
}

private enum PreparationFailure: Error { case injected }
