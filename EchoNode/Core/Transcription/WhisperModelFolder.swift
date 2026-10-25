import Foundation

/// Finds a Whisper variant that an earlier download left on disk, and decides
/// whether it is complete enough to load without asking the Hub again.
///
/// `WhisperKit.download` lays files out as
/// `<downloadBase>/models/argmaxinc/whisperkit-coreml/<variant folder>` and
/// only learns `<variant folder>` from a remote file listing, so a fresh
/// process cannot get the folder from the SDK without a network round trip.
/// This type reads the same layout straight from disk instead.
nonisolated enum WhisperModelFolder {
    /// The compiled models `WhisperKit.loadModels` refuses to start without.
    private static let requiredModels = ["MelSpectrogram", "AudioEncoder", "TextDecoder"]

    /// The Hub repo folder, relative to the download base.
    private static let repositoryPath = "models/argmaxinc/whisperkit-coreml"

    /// The downloaded folder of `variant` under `downloadBase`, or `nil` when
    /// none is present and complete.
    static func existing(variant: String, downloadBase: URL) -> URL? {
        folders(variant: variant, downloadBase: downloadBase).first(where: isComplete)
    }

    /// Any folder of `variant` under `downloadBase`, complete or not — what
    /// "Remove Download" has to delete to clear a damaged download.
    static func anyExisting(variant: String, downloadBase: URL) -> URL? {
        folders(variant: variant, downloadBase: downloadBase).first
    }

    /// `folder` if it is safe to delete: after resolving symlinks it must sit
    /// strictly inside `root` (also resolved). A symlinked repo folder could
    /// otherwise point the match at files outside the Models directory.
    static func deletable(_ folder: URL, under root: URL) -> URL? {
        let resolvedFolder = folder.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedFolder.path.hasPrefix(resolvedRoot.path + "/") else { return nil }
        return folder
    }

    /// The repo prefixes variant folders (for example `openai_whisper-<variant>`),
    /// so this matches on the suffix like the `*<variant>/*` search
    /// `WhisperKit.download` runs remotely.
    private static func folders(variant: String, downloadBase: URL) -> [URL] {
        let repository = downloadBase.appending(path: repositoryPath, directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: repository.path)) ?? []
        return names.sorted()
            .filter { $0.hasSuffix(variant) }
            .map { repository.appending(path: $0, directoryHint: .isDirectory) }
    }

    /// Whether every compiled model WhisperKit loads is fully present — each
    /// bundle needs its descriptor, graph and weights, so a download that
    /// stopped part-way does not pass.
    static func isComplete(_ folder: URL) -> Bool {
        requiredModels.allSatisfy { model in
            let bundle = folder.appending(path: "\(model).mlmodelc", directoryHint: .isDirectory)
            return ["coremldata.bin", "model.mil", "weights/weight.bin"].allSatisfy {
                FileManager.default.fileExists(atPath: bundle.appending(path: $0).path)
            }
        }
    }
}
