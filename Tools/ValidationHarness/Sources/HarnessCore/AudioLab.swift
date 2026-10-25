import Foundation

/// Degradation profiles (M46) — each simulates a real acoustic condition the
/// 2026-07-19 field research documented as a category-wide pain point, so the
/// harness measures how every engine degrades under the exact conditions
/// users actually report, without needing a microphone.
enum DegradationProfile: String, CaseIterable, Codable {
    /// Bluetooth HFP call mode — the #1 hardware complaint across the
    /// category (AirPods as input drop macOS to narrowband). Simulated as
    /// 300–3400 Hz band-limit + an 8 kHz round-trip, the defining
    /// characteristics of narrowband telephony audio.
    case hfp
    /// Pink-noise bed at a fixed seed — café/HVAC-style broadband noise.
    case noise
    /// Small-room reflections via a double echo — untreated home office.
    case reverb
    /// −28 dB gain — a far-from-mic or misconfigured input level.
    case lowGain
}

/// Generates and caches all benchmark audio under `.corpus/` (gitignored —
/// generated audio is never committed, per this repo's standing rule). The
/// cache makes runs reproducible and cheap to re-run: `say` synthesis and
/// ffmpeg degradation each happen once per unique item, then are reused.
enum AudioLab {
    static let corpusRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".corpus", isDirectory: true)

    static var synthDir: URL {
        corpusRoot.appendingPathComponent("synth", isDirectory: true)
    }

    static var degradedDir: URL {
        corpusRoot.appendingPathComponent("degraded", isDirectory: true)
    }

    static var fleursDir: URL {
        corpusRoot.appendingPathComponent("fleurs", isDirectory: true)
    }

    static func ensureDirectories() throws {
        for dir in [synthDir, degradedDir, fleursDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private static func slug(_ s: String) -> String {
        s.map { $0.isLetter || $0.isNumber ? $0 : "_" }.reduce(into: "") { $0.append($1) }
    }

    /// Synthesize (or reuse) a cached 16 kHz mono WAV for a text + voice pair.
    static func synthesizedWAV(id: String, text: String, voice: String) throws -> URL {
        let url = synthDir.appendingPathComponent("\(slug(id))__\(slug(voice)).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        task.arguments = ["-v", voice, "-o", url.path, "--data-format=LEI16@16000", text]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else {
            throw NSError(
                domain: "harness", code: 10,
                userInfo: [NSLocalizedDescriptionKey: "say failed for voice \(voice) (id \(id))"]
            )
        }
        return url
    }

    /// Apply (or reuse) a cached degradation of an existing WAV.
    static func degradedWAV(of input: URL, profile: DegradationProfile) throws -> URL {
        let base = input.deletingPathExtension().lastPathComponent
        let url = degradedDir.appendingPathComponent("\(base)__\(profile.rawValue).wav")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        switch profile {
        case .hfp:
            // Two passes: band-limit + downsample to 8 kHz, then back up to
            // the 16 kHz the engines expect — the information loss of the
            // 8 kHz round-trip is the point.
            let narrow = degradedDir.appendingPathComponent("\(base)__hfp8k.wav")
            defer { try? FileManager.default.removeItem(at: narrow) }
            try runFFmpeg(["-i", input.path, "-af", "highpass=f=300,lowpass=f=3400", "-ar", "8000", "-ac", "1", narrow.path])
            try runFFmpeg(["-i", narrow.path, "-ar", "16000", "-ac", "1", "-sample_fmt", "s16", url.path])
        case .noise:
            try runFFmpeg([
                "-i", input.path,
                "-filter_complex",
                "anoisesrc=color=pink:amplitude=0.045:seed=46[n];[0:a][n]amix=inputs=2:duration=first:normalize=0[out]",
                "-map", "[out]", "-ar", "16000", "-ac", "1", "-sample_fmt", "s16", url.path
            ])
        case .reverb:
            try runFFmpeg([
                "-i", input.path, "-af", "aecho=0.8:0.88:40|55:0.35|0.25",
                "-ar", "16000", "-ac", "1", "-sample_fmt", "s16", url.path
            ])
        case .lowGain:
            try runFFmpeg([
                "-i", input.path, "-af", "volume=-28dB",
                "-ar", "16000", "-ac", "1", "-sample_fmt", "s16", url.path
            ])
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NSError(
                domain: "harness", code: 11,
                userInfo: [NSLocalizedDescriptionKey: "ffmpeg produced no output for \(profile.rawValue)"]
            )
        }
        return url
    }

    private static func runFFmpeg(_ args: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        task.arguments = ["-hide_banner", "-loglevel", "error", "-y"] + args
        let stderr = Pipe()
        task.standardError = stderr
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "harness", code: 12, userInfo: [NSLocalizedDescriptionKey: "ffmpeg failed: \(message)"])
        }
    }
}
