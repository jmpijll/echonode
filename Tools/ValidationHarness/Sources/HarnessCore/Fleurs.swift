import Foundation

/// FLEURS real-human-speech corpus (M46) — CC-BY-4.0, Google's multilingual
/// ASR evaluation set, fetched from the `FluidInference/fleurs-full` Hugging
/// Face mirror (maintained by the same team behind the FluidAudio SDK this
/// app ships). Flat per-language directories of 16 kHz WAVs plus a
/// LibriSpeech-style `<lang>.trans.txt` (`<id> <transcript>` per line,
/// already lowercased and unpunctuated). Downloaded once into
/// `.corpus/fleurs/` (gitignored), reused forever after.
public struct FleursItem {
    public let id: String
    public let language: String
    public let audioURL: URL
    public let reference: String
}

public enum Fleurs {
    /// EchoNode language → FLEURS directory. Spanish is `es_419`
    /// (Latin-American) — the only Spanish FLEURS ships.
    static let langDirs: [String: String] = [
        "en": "en_us", "nl": "nl_nl", "de": "de_de", "fr": "fr_fr", "es": "es_419"
    ]

    private static let apiBase = "https://huggingface.co/api/datasets/FluidInference/fleurs-full/tree/main"
    private static let resolveBase = "https://huggingface.co/datasets/FluidInference/fleurs-full/resolve/main"

    /// Download any missing files for the given languages. Skips files that
    /// already exist with a plausible size, so re-runs are cheap no-ops.
    public static func fetch(languages: [String]) async throws {
        try AudioLab.ensureDirectories()
        for language in languages {
            guard let dir = langDirs[language] else { continue }
            let localDir = AudioLab.fleursDir.appendingPathComponent(dir, isDirectory: true)
            try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)

            let (data, _) = try await URLSession.shared.data(from: URL(string: "\(apiBase)/\(dir)")!)
            struct Entry: Decodable {
                let path: String
                let size: Int?
            }
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            let missing = entries.filter { entry in
                let name = (entry.path as NSString).lastPathComponent
                let local = localDir.appendingPathComponent(name)
                let attrs = try? FileManager.default.attributesOfItem(atPath: local.path)
                let localSize = (attrs?[.size] as? Int) ?? -1
                return localSize != (entry.size ?? -2)
            }
            print("FLEURS \(dir): \(entries.count) files, \(missing.count) to download")

            // Bounded concurrency — 4 parallel downloads (HF 429s above that).
            var iterator = missing.makeIterator()
            try await withThrowingTaskGroup(of: Void.self) { group in
                func addNext() -> Bool {
                    guard let entry = iterator.next() else { return false }
                    let name = (entry.path as NSString).lastPathComponent
                    let remote = URL(string: "\(resolveBase)/\(dir)/\(name)")!
                    let local = localDir.appendingPathComponent(name)
                    group.addTask {
                        // Per-file retry; a persistent failure is reported,
                        // not fatal — one bad file must not kill a
                        // 2,700-file fetch. Re-running resumes cleanly.
                        for attempt in 1 ... 3 {
                            do {
                                let (temp, response) = try await URLSession.shared.download(from: remote)
                                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                                    throw NSError(
                                        domain: "harness", code: 20,
                                        userInfo: [NSLocalizedDescriptionKey: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)"]
                                    )
                                }
                                try? FileManager.default.removeItem(at: local)
                                try FileManager.default.moveItem(at: temp, to: local)
                                return
                            } catch {
                                if attempt == 3 {
                                    print("  FAILED after 3 attempts: \(remote.lastPathComponent) — \(error.localizedDescription)")
                                } else {
                                    try? await Task.sleep(for: .seconds(Double(attempt) * 2))
                                }
                            }
                        }
                    }
                    return true
                }
                for _ in 0 ..< 4 where !addNext() {
                    break
                }
                var completed = 0
                while try await group.next() != nil {
                    completed += 1
                    if completed % 100 == 0 {
                        print("  \(dir): \(completed)/\(missing.count)")
                    }
                    _ = addNext()
                }
            }
        }
    }

    /// Parse the local manifest for one language, optionally sampling a
    /// deterministic subset (fixed seed → same subset every run).
    public static func manifest(language: String, sample: Int?, seed: UInt64 = 46) throws -> [FleursItem] {
        guard let dir = langDirs[language] else { return [] }
        let localDir = AudioLab.fleursDir.appendingPathComponent(dir, isDirectory: true)
        let transURL = localDir.appendingPathComponent("\(dir).trans.txt")
        guard let contents = try? String(contentsOf: transURL, encoding: .utf8) else {
            return [] // not fetched — caller decides whether that's an error
        }
        var items: [FleursItem] = []
        for line in contents.split(separator: "\n") {
            guard let spaceIndex = line.firstIndex(of: " ") else { continue }
            let id = String(line[..<spaceIndex])
            let reference = String(line[line.index(after: spaceIndex)...])
            let audio = localDir.appendingPathComponent("\(id).wav")
            guard FileManager.default.fileExists(atPath: audio.path) else { continue }
            items.append(FleursItem(id: id, language: language, audioURL: audio, reference: reference))
        }
        if let sample, sample < items.count {
            var rng = SplitMix64(seed: seed)
            items.shuffle(using: &rng)
            items = Array(items.prefix(sample))
            items.sort { $0.id < $1.id }
        }
        return items
    }
}
