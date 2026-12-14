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

    /// Whether `remove()` would delete anything.
    var hasFiles: Bool {
        WhisperModelFolder.deletable(downloadBase, under: modelsDirectory) != nil
            && FileManager.default.fileExists(atPath: downloadBase.path)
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
        Self.isComplete(in: repositoryDirectory)
    }

    private static func isComplete(in directory: URL) -> Bool {
        requiredFiles.allSatisfy { isMaterialized(directory.appending(path: $0)) }
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK)
    }

    /// A process can stop between directory renames. Reuse a complete local
    /// set before consulting the legacy cache or fetching anything from Hub.
    func recoverInterruptedMigration() throws {
        guard WhisperModelFolder.deletable(repositoryDirectory, under: modelsDirectory) != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let parent = repositoryDirectory.deletingLastPathComponent()
        guard WhisperModelFolder.deletable(parent, under: modelsDirectory) != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard FileManager.default.fileExists(atPath: parent.path) else { return }
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        let backups = names.filter { $0.hasPrefix(".previous-tokenizer-") }.sorted()
        let staged = names.filter { $0.hasPrefix(".tokenizer-") }.sorted()
        let leftovers = (backups + staged).map { parent.appending(path: $0, directoryHint: .notDirectory) }
        let recoverable = leftovers.filter {
            !Self.isSymbolicLink($0) && WhisperModelFolder.deletable($0, under: modelsDirectory) != nil
        }
        if !isComplete, let complete = recoverable.first(where: Self.isComplete(in:)) {
            if FileManager.default.fileExists(atPath: repositoryDirectory.path) {
                try FileManager.default.removeItem(at: repositoryDirectory)
            }
            try FileManager.default.moveItem(at: complete, to: repositoryDirectory)
        }
        let livePath = repositoryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        // Retry failed cleanup on the next prepare without rejecting a usable tokenizer.
        for leftover in leftovers {
            let resolvedPath = leftover.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedPath != livePath, !livePath.hasPrefix(resolvedPath + "/") else { continue }
            if Self.isSymbolicLink(leftover) {
                // The parent is contained. Unlink this entry without following its target.
                _ = unlink(leftover.path)
            } else if WhisperModelFolder.deletable(leftover, under: modelsDirectory) != nil {
                try? FileManager.default.removeItem(at: leftover)
            }
        }
    }

    /// Copy the whole tokenizer or nothing. Never open a placeholder's contents,
    /// overwrite a complete destination, or change anything in the old cache.
    @discardableResult
    func migrate(
        from legacy: URL,
        moveItem: (URL, URL) throws -> Void = FileManager.default.moveItem(at:to:),
        isMaterialized: (URL) -> Bool = Self.isMaterialized
    ) throws -> Bool {
        try recoverInterruptedMigration()
        guard !isComplete,
              WhisperModelFolder.deletable(repositoryDirectory, under: modelsDirectory) != nil else { return false }
        let files = Self.requiredFiles.map { legacy.appending(path: $0) }
        guard files.allSatisfy(isMaterialized) else { return false }
        let parent = repositoryDirectory.deletingLastPathComponent()
        let staging = parent.appending(path: ".tokenizer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for file in files {
            guard isMaterialized(file) else { return false }
            try FileManager.default.copyItem(at: file, to: staging.appending(path: file.lastPathComponent))
        }
        guard Self.requiredFiles.allSatisfy({ Self.isMaterialized(staging.appending(path: $0)) }) else { return false }
        let backup = parent.appending(path: ".previous-tokenizer-\(UUID().uuidString)", directoryHint: .isDirectory)
        let hadRepository = FileManager.default.fileExists(atPath: repositoryDirectory.path)
        if hadRepository {
            try moveItem(repositoryDirectory, backup)
        }
        do {
            // Publish only a verified, complete directory. No individual file in
            // the live repository is changed, even if either rename fails.
            try moveItem(staging, repositoryDirectory)
        } catch {
            if hadRepository {
                try? FileManager.default.moveItem(at: backup, to: repositoryDirectory)
            }
            throw error
        }
        if hadRepository {
            try? FileManager.default.removeItem(at: backup)
        }
        return true
    }

    func prepare(legacyDirectory: URL?, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard WhisperModelFolder.deletable(repositoryDirectory, under: modelsDirectory) != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try recoverInterruptedMigration()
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
