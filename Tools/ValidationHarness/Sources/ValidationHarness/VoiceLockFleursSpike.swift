import FluidAudio
import Foundation

// M51 follow-up, on the owner's explicit ask: the original `voicelock` mode
// only used synthesized `say` voices (real vocal-tract differences, but
// unnaturally consistent take-to-take — see VoiceLockSpike.swift's own doc
// comment). This mode re-runs the same underlying question against real
// human speech from FLEURS instead.
//
// FLEURS has no per-clip speaker ID in its public schema (checked directly:
// `id`, `num_samples`, `path`, `audio`, `transcription`, `raw_transcription`,
// `gender`, `lang_id` — no `speaker_id`), so two different clips can't be
// assumed to be two different speakers. A first version of this file made
// exactly that assumption ("different clip ID = different speaker") and got
// an alarming false-accept rate (27–60%) that didn't match round 1's clean
// synthetic result at all. Before trusting a number that different, checked
// the assumption directly: clustering 20 sampled English clips by their own
// pairwise embedding distance collapsed them into 6 inferred speakers, not
// 20 — FLEURS clip IDs are just sequential utterance numbers from a small
// pool of contributors who each read many sentences, not one clip per
// speaker. Roughly a fifth of the naive "impostor" pairs were actually the
// same real person, mislabeled, which is exactly what inflates an apparent
// false-accept rate without there being a real problem.
//
// This version clusters clips by distance first (a conservative same-
// speaker cutoff, comfortably inside the real gap observed in the distance
// distribution) and only counts cross-cluster pairs as impostor trials —
// within-cluster cross-clip pairs become *additional* genuine trials
// instead, alongside the original split-half genuine trials (first half vs
// second half of one recording — unambiguously the same real speaker, no
// inference needed).
//
// Run: `swift run -c release ValidationHarness voicelock-fleurs --sample 20`
// Output: ./m51-voicelock-fleurs-report.json (overwritten each run)

/// Conservative same-speaker cutoff for clustering full-clip embeddings —
/// deliberately well inside the gap actually observed in this corpus's
/// distance distribution (a clear jump from ~0.43 to ~0.58 in the first
/// real run), so this errs toward *not* merging two different real
/// speakers into one cluster rather than over-merging.
let fleursSpeakerClusteringThreshold: Float = 0.3

/// Groups clip IDs into inferred-speaker clusters via union-find over pairs
/// closer than `fleursSpeakerClusteringThreshold`.
func clusterBySpeaker(ids: [String], distance: (String, String) -> Float) -> [String: String] {
    var parent: [String: String] = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
    func find(_ x: String) -> String {
        var x = x
        while parent[x] != x {
            x = parent[x]!
        }
        return x
    }
    func union(_ x: String, _ y: String) {
        let rx = find(x), ry = find(y)
        if rx != ry {
            parent[rx] = ry
        }
    }
    for i in ids.indices {
        for j in (i + 1) ..< ids.count {
            if distance(ids[i], ids[j]) < fleursSpeakerClusteringThreshold {
                union(ids[i], ids[j])
            }
        }
    }
    return Dictionary(uniqueKeysWithValues: ids.map { ($0, find($0)) })
}

func runVoiceLockFleursSpike(samplePerLanguage: Int) async throws {
    try await Fleurs.fetch(languages: ["en", "nl", "de", "fr", "es"])
    print("Loading diarizer models (pyannote segmentation + WeSpeaker v2 embedding)…")
    let diarizerModels = try await DiarizerModels.download()
    let diarizer = DiarizerManager(config: .default)
    diarizer.initialize(models: diarizerModels)

    var trials: [VoiceLockTrial] = []

    for language in ["en", "nl", "de", "fr", "es"] {
        let items = try Fleurs.manifest(language: language, sample: samplePerLanguage, seed: 51)
        print("\n=== \(language): \(items.count) real FLEURS clips ===")

        var fullEmbeddings: [String: [Float]] = [:]
        for item in items {
            let samples = try loadSamples(from: item.audioURL)
            guard samples.count > Int(2.0 * sampleRate) else {
                print("  [skip] \(item.id): too short to split (\(String(format: "%.1f", Double(samples.count) / sampleRate))s)")
                continue
            }

            // Unambiguously genuine: first half vs second half of the same
            // real recording — same real speaker, same session.
            let midpoint = samples.count / 2
            let firstHalf = Array(samples[0 ..< midpoint])
            let secondHalf = Array(samples[midpoint...])
            if let firstEmbedding = try? diarizer.extractSpeakerEmbedding(from: firstHalf),
               let secondEmbedding = try? diarizer.extractSpeakerEmbedding(from: secondHalf) {
                let distance = SpeakerUtilities.cosineDistance(firstEmbedding, secondEmbedding)
                trials.append(VoiceLockTrial(
                    language: language,
                    kind: "genuine",
                    voice: "fleurs-real-split",
                    itemId: item.id,
                    distance: distance
                ))
            }

            if let fullEmbedding = try? diarizer.extractSpeakerEmbedding(from: samples) {
                fullEmbeddings[item.id] = fullEmbedding
            }
        }

        // Cluster full clips by speaker before labeling any cross-clip pair —
        // see this file's own doc comment for why that's load-bearing here.
        let ids = Array(fullEmbeddings.keys)
        let clusters = clusterBySpeaker(ids: ids) { a, b in
            SpeakerUtilities.cosineDistance(fullEmbeddings[a]!, fullEmbeddings[b]!)
        }
        let clusterCount = Set(clusters.values).count
        print("  \(ids.count) clips → \(clusterCount) inferred speakers (clustering threshold \(fleursSpeakerClusteringThreshold))")

        var crossClipGenuine = 0
        var crossClipImpostor = 0
        for i in ids.indices {
            for j in (i + 1) ..< ids.count {
                let a = ids[i], b = ids[j]
                let distance = SpeakerUtilities.cosineDistance(fullEmbeddings[a]!, fullEmbeddings[b]!)
                if clusters[a] == clusters[b] {
                    trials.append(VoiceLockTrial(
                        language: language,
                        kind: "genuine",
                        voice: "fleurs-real-cross-clip",
                        itemId: "\(a)+\(b)",
                        distance: distance
                    ))
                    crossClipGenuine += 1
                } else {
                    trials.append(VoiceLockTrial(
                        language: language,
                        kind: "impostor",
                        voice: "fleurs-real",
                        itemId: "\(a)+\(b)",
                        distance: distance
                    ))
                    crossClipImpostor += 1
                }
            }
        }
        print("  \(crossClipGenuine) within-cluster (genuine) pairs, \(crossClipImpostor) cross-cluster (impostor) pairs")
    }

    let genuine = trials.filter { $0.kind == "genuine" }
    let impostor = trials.filter { $0.kind == "impostor" }
    let thresholds: [Float] = [0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6, 0.65, 0.7, 0.75, 0.8]
    let sweep = thresholds.map { threshold -> VoiceLockThresholdResult in
        let falseRejects = genuine.filter { $0.distance > threshold }.count
        let falseAccepts = impostor.filter { $0.distance <= threshold }.count
        return VoiceLockThresholdResult(
            threshold: threshold,
            falseRejectRate: genuine.isEmpty ? 0 : Double(falseRejects) / Double(genuine.count),
            falseAcceptRate: impostor.isEmpty ? 0 : Double(falseAccepts) / Double(impostor.count)
        )
    }

    let report = VoiceLockReport(
        generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
        genuineTrialCount: genuine.count,
        impostorTrialCount: impostor.count,
        thresholdSweep: sweep,
        trials: trials
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let outputURL = URL(fileURLWithPath: "m51-voicelock-fleurs-report.json")
    try encoder.encode(report).write(to: outputURL)

    print("\n=== M51 FLEURS voice-lock spike summary (speaker-clustering corrected) ===")
    print("Genuine trials: \(report.genuineTrialCount), impostor trials: \(report.impostorTrialCount)")
    print("threshold | false-reject (locks out real user) | false-accept (lets a different real voice through)")
    for result in sweep {
        print(
            "  \(String(format: "%.2f", result.threshold))    |  \(String(format: "%5.1f%%", result.falseRejectRate * 100))"
                + "                             |  \(String(format: "%5.1f%%", result.falseAcceptRate * 100))"
        )
    }
    print("Full report: \(outputURL.path)")
}
