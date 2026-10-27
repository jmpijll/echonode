import FluidAudio
import Foundation

/// Offline VBx diarization of a whole file, scored against an RTTM with FluidAudio's
/// own DER code. Collar 0.25 s, overlapped reference speech kept in the score (the
/// upstream AMI numbers use ignoreOverlap=true, which this scorer does not offer,
/// so these numbers are stricter than the upstream ones).
func runDiarization(audio: String, rttm: String, out: String, threshold: Double?) async throws {
    var config = OfflineDiarizerConfig.default
    if let threshold {
        config.clustering.threshold = threshold
    }
    let manager = OfflineDiarizerManager(config: config)
    let (_, loadSeconds) = try await timed { try await manager.prepareModels() }
    print("diarizer models: \(fmt(loadSeconds)) s, footprint \(fmt(currentFootprintMB())) MB")

    let url = URL(fileURLWithPath: audio)
    let samples = try AudioConverter().resampleAudioFile(url)
    let seconds = Double(samples.count) / 16000
    let (result, elapsed) = try await timed { try await manager.process(audio: samples) }
    print(
        "diarize: \(fmt(elapsed)) s for \(fmt(seconds)) s = \(fmt(seconds / elapsed, 0))x real time; peak footprint \(fmt(peakFootprintMB())) MB"
    )

    let turns = result.segments.map {
        SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
    }
    try writeJSON(turns, out)
    let hypothesis = turns.map { DERSpeakerSegment(speaker: $0.speaker, start: $0.start, end: $0.end) }

    let reference = try String(contentsOfFile: rttm, encoding: .utf8).split(separator: "\n").compactMap { line -> DERSpeakerSegment? in
        let fields = line.split(separator: " ")
        guard fields.count >= 8, fields[0] == "SPEAKER", let start = Double(fields[3]), let length = Double(fields[4]) else { return nil }
        return DERSpeakerSegment(speaker: String(fields[7]), start: start, end: start + length)
    }
    let referenceSpeakers = Set(reference.map(\.speaker)).count
    let hypothesisSpeakers = Set(turns.map(\.speaker)).count
    // Scored three ways: strict (overlap counted), and with reference-overlap regions
    // cut out of both sides, which is how the upstream AMI table is scored (ignoreOverlap).
    let overlaps = overlapIntervals(reference)
    let strictRef = reference
    let cutRef = subtract(reference, overlaps)
    let cutHyp = subtract(hypothesis, overlaps)
    let overlapSeconds = overlaps.reduce(0) { $0 + ($1.1 - $1.0) }
    print("reference overlap (2+ speakers at once): \(fmt(overlapSeconds)) s")
    for (label, ref, hyp, collar) in [
        ("strict, collar 0.25", strictRef, hypothesis, 0.25),
        ("strict, collar 0", strictRef, hypothesis, 0.0),
        ("ignore overlap, collar 0.25", cutRef, cutHyp, 0.25)
    ] {
        let der = DiarizationDER.compute(ref: ref, hyp: hyp, collar: collar)
        let total = max(der.totalRefSpeech, 0.001)
        print(
            "\(label): DER \(fmt(der.der * 100))%  miss \(fmt(der.miss / total * 100))%  false alarm \(fmt(der.falseAlarm / total * 100))%  confusion \(fmt(der.confusion / total * 100))%  (scored reference speech \(fmt(der.totalRefSpeech)) s)"
        )
    }
    print("speakers: reference \(referenceSpeakers), hypothesis \(hypothesisSpeakers); turns \(turns.count)")
}

private func overlapIntervals(_ segments: [DERSpeakerSegment]) -> [(Double, Double)] {
    var events: [(Double, Int)] = []
    for segment in segments {
        events.append((segment.start, 1))
        events.append((segment.end, -1))
    }
    events.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    var active = 0
    var openedAt = 0.0
    var result: [(Double, Double)] = []
    for (time, delta) in events {
        let before = active
        active += delta
        if before < 2, active >= 2 {
            openedAt = time
        }
        if before >= 2, active < 2, time > openedAt {
            result.append((openedAt, time))
        }
    }
    return result
}

private func subtract(_ segments: [DERSpeakerSegment], _ cuts: [(Double, Double)]) -> [DERSpeakerSegment] {
    var result: [DERSpeakerSegment] = []
    for segment in segments {
        var pieces = [(segment.start, segment.end)]
        for cut in cuts where cut.1 > segment.start && cut.0 < segment.end {
            pieces = pieces.flatMap { piece -> [(Double, Double)] in
                if cut.1 <= piece.0 || cut.0 >= piece.1 {
                    return [piece]
                }
                var out: [(Double, Double)] = []
                if cut.0 > piece.0 {
                    out.append((piece.0, cut.0))
                }
                if cut.1 < piece.1 {
                    out.append((cut.1, piece.1))
                }
                return out
            }
        }
        result += pieces.map { DERSpeakerSegment(speaker: segment.speaker, start: $0.0, end: $0.1) }
    }
    return result
}
