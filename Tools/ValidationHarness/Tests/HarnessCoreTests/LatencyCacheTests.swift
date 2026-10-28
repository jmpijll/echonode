import Foundation
@testable import HarnessCore
import Testing

struct LatencyCacheTests {
    @Test func timingFailsClosedWithoutAnIsolatedCopyOrRequiredAsset() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try LatencyModelFiles(path: nil, realModelsDirectory: real) }
        #expect(throws: (any Error).self) { try LatencyModelFiles(path: real.path, realModelsDirectory: real) }
        let copy = root.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        let files = try LatencyModelFiles(path: copy.path, realModelsDirectory: real)
        #expect(throws: (any Error).self) { try files.require("missing-model.mlmodelc") }
        #expect(throws: (any Error).self) { try files.require("../real") }
        try FileManager.default.createSymbolicLink(at: copy.appendingPathComponent("model"), withDestinationURL: real)
        #expect(throws: (any Error).self) { try LatencyModelFiles(path: copy.path, realModelsDirectory: real) }
    }
}
