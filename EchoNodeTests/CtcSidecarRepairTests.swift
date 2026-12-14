@testable import EchoNode
import Foundation
import Testing

struct CtcSidecarRepairTests {
    private let tokenizer = Data(#"{"model":{"vocab":{"hello":0}}}"#.utf8)
    private let vocabulary = Data(#"{"0":"hello"}"#.utf8)

    private func withDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory)
    }

    private func repair(
        in directory: URL, fetch: @escaping (CtcSidecar) async throws -> Data
    ) -> CtcSidecarRepair {
        CtcSidecarRepair(directory: directory, expectedDigest: { sidecar in
            CtcSidecarRepair.digest(sidecar == .tokenizer ? tokenizer : vocabulary)
        }, fetch: fetch)
    }

    @Test func repairsBothMissingFilesThenLoadsOffline() async throws {
        try await withDirectory { parent in
            let dir = parent.appending(path: "new-model")
            let installed = try await repair(in: dir) { $0 == .tokenizer ? tokenizer : vocabulary }.repairIfNeeded()
            #expect(installed == [.tokenizer, .vocabulary])
            let offline = repair(in: dir) { _ in throw URLError(.notConnectedToInternet) }
            #expect(try await offline.repairIfNeeded().isEmpty)
        }
    }

    @Test(arguments: CtcSidecar.allCases)
    func repairsOnlyTheDamagedFile(damaged: CtcSidecar) async throws {
        try await withDirectory { dir in
            try tokenizer.write(to: dir.appending(path: CtcSidecar.tokenizer.rawValue))
            try vocabulary.write(to: dir.appending(path: CtcSidecar.vocabulary.rawValue))
            // Valid JSON with the wrong token mapping can load successfully.
            try Data(#"{"0":"different word"}"#.utf8).write(to: dir.appending(path: damaged.rawValue))
            let bundle = dir.appending(path: "AudioEncoder.mlmodelc")
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
            let weights = bundle.appending(path: "weights.bin")
            try Data([42]).write(to: weights)
            let repaired = try await repair(in: dir) { sidecar in
                #expect(sidecar == damaged)
                return sidecar == .tokenizer ? tokenizer : vocabulary
            }.repairIfNeeded()
            #expect(repaired == [damaged])
            #expect(try Data(contentsOf: weights) == Data([42]))
        }
    }

    @Test func interruptedRepairCanResumeWithoutRepeatingTheFirstDownload() async throws {
        try await withDirectory { dir in
            let file = dir.appending(path: CtcSidecar.vocabulary.rawValue)
            let original = Data("truncated".utf8)
            try original.write(to: file)
            let interrupted = repair(in: dir) { $0 == .tokenizer ? tokenizer : Data("unexpected".utf8) }
            await #expect(throws: CtcSidecarRepair.Failure.unexpectedContents(.vocabulary)) {
                try await interrupted.repairIfNeeded()
            }
            #expect(try Data(contentsOf: file) == original)
            #expect(try Data(contentsOf: dir.appending(path: CtcSidecar.tokenizer.rawValue)) == tokenizer)
            let resumed = try await repair(in: dir) { _ in vocabulary }.repairIfNeeded()
            #expect(resumed == [.vocabulary])
        }
    }
}
