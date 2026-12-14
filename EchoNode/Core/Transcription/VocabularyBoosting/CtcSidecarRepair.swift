import CryptoKit
import FluidAudio
import Foundation

nonisolated enum CtcSidecar: String, CaseIterable {
    case tokenizer = "tokenizer.json"
    case vocabulary = "vocab.json"

    /// Digests of the two published 110M files. The Core ML head has 1,024 token
    /// IDs plus blank. Even loadable JSON can assign a word to the wrong logit.
    var sha256: String {
        switch self {
        case .tokenizer: "9f7c517c0bf644b1b690ab037bab4d4c53aecd38e047e7154d011013ab9160db"
        case .vocabulary: "319d386eead79aadc80df9c3ecc8340d1a727efb7c02a8847eb940380dd61e1f"
        }
    }
}

struct CtcSidecarRepair {
    enum Failure: Error, Equatable {
        case unexpectedContents(CtcSidecar)
    }

    let directory: URL
    var expectedDigest: (CtcSidecar) -> String = { $0.sha256 }
    var fetch: (CtcSidecar) async throws -> Data = CtcSidecarRepair.download

    /// A healthy offline cache needs only two small reads. An interrupted repair
    /// leaves prior files intact and the next prepare retries each missing file.
    @discardableResult
    func repairIfNeeded() async throws -> [CtcSidecar] {
        var repaired: [CtcSidecar] = []
        for sidecar in CtcSidecar.allCases {
            let file = directory.appending(path: sidecar.rawValue)
            let expected = expectedDigest(sidecar)
            if let cached = try? Data(contentsOf: file), Self.digest(cached) == expected {
                continue
            }

            let bytes = try await fetch(sidecar)
            guard Self.digest(bytes) == expected else { throw Failure.unexpectedContents(sidecar) }
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
            repaired.append(sidecar)
        }
        return repaired
    }

    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func download(_ sidecar: CtcSidecar) async throws -> Data {
        let url = try ModelRegistry.resolveModel(
            CtcModelVariant.ctc110m.repo.remotePath, sidecar.rawValue,
            revision: "accdafd8cf8a2ff1cabe3c11e54416b405d409aa"
        )
        return try await ModelHub.fetchFile(from: url, description: "CTC " + sidecar.rawValue)
    }
}
