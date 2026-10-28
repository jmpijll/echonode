import ArgmaxCore
import Darwin
import Foundation

/// WhisperKit treats tokenizerFolder as a Hub download base, then appends
/// models/openai/whisper-large-v3. Keep that entire cache beside the weights.
nonisolated struct WhisperTokenizerStorage: Sendable {
    static let requiredFiles = ["tokenizer.json", "tokenizer_config.json", "config.json"]
    let modelsDirectory: URL

    var downloadBase: URL {
        modelsDirectory.appending(path: "whisper-tokenizer", directoryHint: .isDirectory)
    }

    var repositoryDirectory: URL {
        downloadBase.appending(path: "models/openai/whisper-large-v3", directoryHint: .isDirectory)
    }

    static func legacyDirectory(home: URL) -> URL {
        home.appending(path: "Documents/huggingface/models/openai/whisper-large-v3", directoryHint: .isDirectory)
    }

    /// Metadata only: resource values never request an iCloud download. The
    /// dataless flag also catches File Provider placeholders outside iCloud.
    static func isMaterialized(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]), values.isRegularFile == true, values.isSymbolicLink != true else { return false }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return hasLocalContents(
            isUbiquitous: values.isUbiquitousItem == true,
            status: values.ubiquitousItemDownloadingStatus, flags: info.st_flags
        )
    }

    static func hasLocalContents(isUbiquitous: Bool, status: URLUbiquitousItemDownloadingStatus?, flags: UInt32) -> Bool {
        guard flags & UInt32(SF_DATALESS) == 0 else { return false }
        return !isUbiquitous || status == .current || status == .downloaded
    }

    var isComplete: Bool {
        Self.requiredFiles.allSatisfy { Self.isMaterialized(repositoryDirectory.appending(path: $0)) }
    }

    /// Copy the whole tokenizer or nothing. Never open a placeholder's contents,
    /// overwrite a complete destination, or change anything in the old cache.
    @discardableResult
    func migrate(
        from legacy: URL,
        isMaterialized: (URL) -> Bool = Self.isMaterialized
    ) throws -> Bool {
        guard !isComplete,
              WhisperModelFolder.deletable(repositoryDirectory, under: modelsDirectory) != nil else { return false }
        let files = Self.requiredFiles.map { legacy.appending(path: $0) }
        guard files.allSatisfy(isMaterialized) else { return false }
        let staging = downloadBase.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for file in files {
            guard isMaterialized(file) else { return false }
            try FileManager.default.copyItem(at: file, to: staging.appending(path: file.lastPathComponent))
        }
        try FileManager.default.createDirectory(at: repositoryDirectory, withIntermediateDirectories: true)
        for name in Self.requiredFiles {
            let target = repositoryDirectory.appending(path: name)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: staging.appending(path: name), to: target)
        }
        return true
    }

    func prepare(legacyDirectory: URL?, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard WhisperModelFolder.deletable(repositoryDirectory, under: modelsDirectory) != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if !isComplete, let legacyDirectory {
            // A missing or unreadable legacy cache should not prevent a fresh download.
            _ = try? migrate(from: legacyDirectory)
        }
        if !isComplete {
            let hub = HubApiWrapper(downloadBase: downloadBase)
            _ = try await hub.snapshot(from: .init(id: "openai/whisper-large-v3"), matching: Self.requiredFiles) {
                progress($0.fractionCompleted)
            }
        }
        guard isComplete else { throw CocoaError(.fileReadNoSuchFile) }
        progress(1)
    }

    func remove() throws {
        guard WhisperModelFolder.deletable(downloadBase, under: modelsDirectory) != nil,
              FileManager.default.fileExists(atPath: downloadBase.path) else { return }
        try FileManager.default.removeItem(at: downloadBase)
    }
}
