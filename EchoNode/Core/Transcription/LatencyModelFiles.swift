#if DEBUG || VALIDATION_HARNESS
    import Foundation

    /// Timing probes require an explicit, disposable copy. Canonicalize both
    /// roots and every descendant before giving any SDK a path it could modify.
    nonisolated struct LatencyModelFiles {
        let directory: URL

        init(path: String?, realModelsDirectory: URL) throws {
            guard let path else { throw Failure.missingCopy }
            let directory = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            let real = realModelsDirectory.resolvingSymlinksInPath().standardizedFileURL
            let temporaryRoots = [URL(fileURLWithPath: "/tmp"), FileManager.default.temporaryDirectory]
            guard temporaryRoots.contains(where: { directory.path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }),
                  directory != real, !directory.path.hasPrefix(real.path + "/")
            else { throw Failure.missingCopy }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw Failure.missingCopy
            }
            // Reject links before SDK code can follow them back into the owner's cache.
            guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
                throw Failure.missingCopy
            }
            for case let entry as URL in entries {
                guard try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw Failure.missingCopy }
            }
            self.directory = directory
        }

        func require(_ relativePath: String) throws -> URL {
            let url = directory.appendingPathComponent(relativePath).standardizedFileURL
            guard url.path.hasPrefix(directory.path + "/"), FileManager.default.fileExists(atPath: url.path) else {
                throw Failure.missingAsset(relativePath)
            }
            return url
        }

        enum Failure: LocalizedError {
            case missingCopy
            case missingAsset(String)

            var errorDescription: String? {
                switch self {
                case .missingCopy:
                    "Timing requires ECHONODE_VALIDATION_MODELS_DIRECTORY "
                        + "pointing to an existing isolated temporary Models copy (no symlinks)."
                case let .missingAsset(path): "Missing cached timing asset: \(path). Timing never downloads or repairs models."
                }
            }
        }
    }
#endif
