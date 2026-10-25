import FluidAudio
import Foundation

// M60 research question (docs/AUDIT-2026-07-30.md §2.3): the shipped app
// extracts a voice-lock verification embedding from the *full untrimmed*
// recording (`audio.stop()`'s raw samples, before any VAD trim) — it
// includes whatever silence sits between the hotkey press and the first
// word, and the last word and the hotkey release. M51's own FLEURS
// validation never tested this: FLEURS clips are already speech-dense
// (pre-segmented single utterances), so that validation's real numbers say
// nothing about how much untrimmed silence actually distorts the embedding.
//
// This spike pads real FLEURS clips with varying amounts of leading +
// trailing digital silence and measures two things against the *same*
// clip's own clean (unpadded) embedding — enrollment (`VoiceEnrollmentRecorder`)
// always produces a clean, deliberately-bookended recording, so "clean
// enrollment vs. padded verification" is the real shape of the shipped
// mismatch, not "padded vs. padded":
//
// 1. Self-distance: plain embedding vs. the padded version of the identical
//    audio. Isolates padding's own effect, no real speaker difference
//    possible since it's literally the same recording.
// 2. Cross-clip distance under padding: does padding push a genuine
//    (same-speaker) pair's distance up toward the impostor range, or an
//    impostor pair's distance down toward the genuine range, relative to
//    the plain-audio baseline M51 already established (≈0.5 threshold,
//    genuine max ~0.48, impostor min ~0.31 per docs/M51-VOICELOCK-REPORT.md)?
//
// Run: `swift run -c release ValidationHarness voicelock-silence --sample 15`
// Output: ./m60-voicelock-silence-report.json (overwritten each run)

/// Leading+trailing silence added per side, in seconds — spans a realistic
/// range of hotkey-hold habits, from a quick starter to someone who pauses
/// to collect their thoughts after pressing the hotkey.
let silencePaddingDurationsSeconds: [Double] = [0.5, 1.5, 3.0]

struct SilenceSelfTrial: Codable {
    let language: String
    let itemId: String
    let paddingSeconds: Double
    let selfDistance: Float
}

struct SilenceCrossTrial: Codable {
    let language: String
    let kind: String // "genuine" (same inferred speaker) or "impostor"
    let itemA: String
    let itemB: String
    let paddingSeconds: Double
    /// Clip A's *padded* embedding vs. clip B's *plain* embedding — padded
    /// (untrimmed) verification against a clean (trimmed) enrollment.
    let distance: Float
}

struct VoiceLockSilenceReport: Codable {
    let generatedAtISO8601: String
    let selfTrials: [SilenceSelfTrial]
    let crossTrials: [SilenceCrossTrial]
}

func runVoiceLockSilenceSpike(samplePerLanguage: Int) async throws {
    try await Fleurs.fetch(languages: ["en", "nl", "de", "fr", "es"])
    print("Loading diarizer models (pyannote segmentation + WeSpeaker v2 embedding)…")
    let diarizerModels = try await DiarizerModels.download()
    let diarizer = DiarizerManager(config: .default)
    diarizer.initialize(models: diarizerModels)

    var selfTrials: [SilenceSelfTrial] = []
    var crossTrials: [SilenceCrossTrial] = []

    for language in ["en", "nl", "de", "fr", "es"] {
        let items = try Fleurs.manifest(language: language, sample: samplePerLanguage, seed: 60)
        print("\n=== \(language): \(items.count) real FLEURS clips ===")

        var plainEmbeddings: [String: [Float]] = [:]
        var paddedEmbeddings: [Double: [String: [Float]]] = Dictionary(
            uniqueKeysWithValues: silencePaddingDurationsSeconds.map { ($0, [:]) }
        )

        for item in items {
            let samples = try loadSamples(from: item.audioURL)
            guard samples.count > Int(2.0 * sampleRate),
                  let plainEmbedding = try? diarizer.extractSpeakerEmbedding(from: samples)
            else {
                print("  [skip] \(item.id): too short or embedding failed")
                continue
            }
            plainEmbeddings[item.id] = plainEmbedding

            for duration in silencePaddingDurationsSeconds {
                let padCount = Int(duration * sampleRate)
                let silence = [Float](repeating: 0, count: padCount)
                let padded = silence + samples + silence
                guard let paddedEmbedding = try? diarizer.extractSpeakerEmbedding(from: padded) else { continue }
                paddedEmbeddings[duration]?[item.id] = paddedEmbedding
                let selfDistance = SpeakerUtilities.cosineDistance(plainEmbedding, paddedEmbedding)
                selfTrials.append(SilenceSelfTrial(
                    language: language, itemId: item.id, paddingSeconds: duration, selfDistance: selfDistance
                ))
            }
        }
        print("  \(plainEmbeddings.count) usable clips")

        // Same conservative clustering cutoff VoiceLockFleursSpike.swift
        // uses, applied to the plain embeddings only — this is the "ground
        // truth" speaker grouping padding is tested against.
        let ids = Array(plainEmbeddings.keys)
        let clusters = clusterBySpeaker(ids: ids) { a, b in
            SpeakerUtilities.cosineDistance(plainEmbeddings[a]!, plainEmbeddings[b]!)
        }
        for duration in silencePaddingDurationsSeconds {
            guard let padded = paddedEmbeddings[duration] else { continue }
            for i in ids.indices {
                for j in (i + 1) ..< ids.count {
                    let a = ids[i], b = ids[j]
                    guard let paddedA = padded[a], let plainB = plainEmbeddings[b] else { continue }
                    let distance = SpeakerUtilities.cosineDistance(paddedA, plainB)
                    let kind = clusters[a] == clusters[b] ? "genuine" : "impostor"
                    crossTrials.append(SilenceCrossTrial(
                        language: language, kind: kind, itemA: a, itemB: b, paddingSeconds: duration, distance: distance
                    ))
                }
            }
        }
    }

    let report = VoiceLockSilenceReport(
        generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
        selfTrials: selfTrials,
        crossTrials: crossTrials
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let outputURL = URL(fileURLWithPath: "m60-voicelock-silence-report.json")
    try encoder.encode(report).write(to: outputURL)

    print("\n=== M60 voice-lock silence-padding spike summary ===")
    print("\n-- Self-distance (same clip, plain vs. padded) --")
    for duration in silencePaddingDurationsSeconds {
        let ofDuration = selfTrials.filter { $0.paddingSeconds == duration }
        guard !ofDuration.isEmpty else { continue }
        let distances = ofDuration.map(\.selfDistance)
        let avg = distances.reduce(0, +) / Float(distances.count)
        let max = distances.max() ?? 0
        print("  +\(duration)s/side (n=\(distances.count)): avg \(String(format: "%.3f", avg)), max \(String(format: "%.3f", max))")
    }

    print("\n-- Cross-clip distance under padding (padded A vs. plain B) --")
    print("padding | genuine avg (max)      | impostor avg (min)")
    for duration in silencePaddingDurationsSeconds {
        let genuine = crossTrials.filter { $0.paddingSeconds == duration && $0.kind == "genuine" }.map(\.distance)
        let impostor = crossTrials.filter { $0.paddingSeconds == duration && $0.kind == "impostor" }.map(\.distance)
        guard !genuine.isEmpty, !impostor.isEmpty else { continue }
        let genuineAvg = genuine.reduce(0, +) / Float(genuine.count)
        let genuineMax = genuine.max() ?? 0
        let impostorAvg = impostor.reduce(0, +) / Float(impostor.count)
        let impostorMin = impostor.min() ?? 0
        print(
            "  +\(duration)s   | \(String(format: "%.3f", genuineAvg)) (\(String(format: "%.3f", genuineMax)))"
                + "          | \(String(format: "%.3f", impostorAvg)) (\(String(format: "%.3f", impostorMin)))"
        )
    }
    print("\nFull report: \(outputURL.path)")
}
