import FluidAudio
import Foundation

// M51's research-first spike: "only transcribe me" — gate capture on speaker
// similarity to an enrolled reference so a TV, partner, or colleague doesn't
// leak into the transcript. FluidAudio already ships the real primitives
// (`DiarizerManager.extractSpeakerEmbedding`, `SpeakerUtilities
// .cosineDistance`) — this measures whether they're accurate enough to gate
// on, using the M46 multi-voice matrix's real distinct `say` voices as
// speaker proxies (per the roadmap's own framing: "different synthesized
// voices double as different speakers").
//
// Run: `swift run -c release ValidationHarness voicelock`
// Output: ./m51-voicelock-report.json (overwritten each run)

/// Each language's default corpus voice — the "enrolled speaker."
private let voiceLockDefaultVoices: [String: String] = [
    "en": "Samantha", "nl": "Xander", "de": "Anna", "fr": "Thomas", "es": "Monica"
]

struct VoiceLockTrial: Codable {
    let language: String
    let kind: String // "genuine" (same speaker, different utterance) or "impostor" (different speaker)
    let voice: String
    let itemId: String
    let distance: Float
}

struct VoiceLockThresholdResult: Codable {
    let threshold: Float
    /// Genuine trials wrongly rejected (locked out the real user).
    let falseRejectRate: Double
    /// Impostor trials wrongly accepted (let someone else's voice through).
    let falseAcceptRate: Double
}

struct VoiceLockReport: Codable {
    let generatedAtISO8601: String
    let genuineTrialCount: Int
    let impostorTrialCount: Int
    let thresholdSweep: [VoiceLockThresholdResult]
    let trials: [VoiceLockTrial]
}

func runVoiceLockSpike() async throws {
    print("Loading diarizer models (pyannote segmentation + WeSpeaker v2 embedding)…")
    let diarizerModels = try await DiarizerModels.download()
    let diarizer = DiarizerManager(config: .default)
    diarizer.initialize(models: diarizerModels)

    var trials: [VoiceLockTrial] = []

    for language in ["en", "nl", "de", "fr", "es"] {
        guard let defaultVoice = voiceLockDefaultVoices[language] else { continue }
        let languageItems = corpus.filter { $0.language == language && $0.voice == defaultVoice }
        guard let enrollItem = languageItems.first else { continue }

        let enrollAudio = try AudioLab.synthesizedWAV(id: enrollItem.id, text: enrollItem.text, voice: defaultVoice)
        let enrollSamples = try loadSamples(from: enrollAudio)
        let enrollEmbedding = try diarizer.extractSpeakerEmbedding(from: enrollSamples)
        print("\n=== \(language) (enrolled: \(defaultVoice), via \"\(enrollItem.id)\") ===")

        // Genuine trials: the same enrolled voice, different sentences.
        for item in languageItems.dropFirst() {
            let audio = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: defaultVoice)
            let samples = try loadSamples(from: audio)
            guard let embedding = try? diarizer.extractSpeakerEmbedding(from: samples) else {
                print("  [skip] \(item.id): embedding extraction failed")
                continue
            }
            let distance = SpeakerUtilities.cosineDistance(enrollEmbedding, embedding)
            print("  genuine  \(item.id): distance \(String(format: "%.3f", distance))")
            trials.append(VoiceLockTrial(language: language, kind: "genuine", voice: defaultVoice, itemId: item.id, distance: distance))
        }

        // Impostor trials: every other installed voice for this language, on
        // the M46 multi-voice matrix's own texts.
        for voice in VoiceInventory.alternateVoices(for: language) {
            let items = corpus.filter { multiVoiceTextIDs.contains($0.id) && $0.language == language }
            for item in items {
                let audio = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: voice)
                let samples = try loadSamples(from: audio)
                guard let embedding = try? diarizer.extractSpeakerEmbedding(from: samples) else {
                    print("  [skip] \(item.id) (\(voice)): embedding extraction failed")
                    continue
                }
                let distance = SpeakerUtilities.cosineDistance(enrollEmbedding, embedding)
                print("  impostor \(item.id) (\(voice)): distance \(String(format: "%.3f", distance))")
                trials.append(VoiceLockTrial(language: language, kind: "impostor", voice: voice, itemId: item.id, distance: distance))
            }
        }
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
    let outputURL = URL(fileURLWithPath: "m51-voicelock-report.json")
    try encoder.encode(report).write(to: outputURL)

    print("\n=== M51 voice-lock spike summary ===")
    print("Genuine trials: \(report.genuineTrialCount), impostor trials: \(report.impostorTrialCount)")
    print("threshold | false-reject (locks out real user) | false-accept (lets impostor through)")
    for result in sweep {
        print(
            "  \(String(format: "%.2f", result.threshold))    |  \(String(format: "%5.1f%%", result.falseRejectRate * 100))"
                + "                             |  \(String(format: "%5.1f%%", result.falseAcceptRate * 100))"
        )
    }
    print("Full report: \(outputURL.path)")
}
