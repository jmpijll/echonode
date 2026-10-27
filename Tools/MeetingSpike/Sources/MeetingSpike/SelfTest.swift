import FluidAudio
import Foundation

/// Parity check for the scoring order, with answers worked out by hand.
///
/// Reference A 0-10 s, B 10-20 s; collar 8 s leaves only 4-6 s and 14-16 s scorable.
/// Hypothesis: P = 4-6 s and 10-14 s, Q = 14-15 s. On the full data P overlaps B for 4 s and
/// A for 2 s, so a map-before-mask scorer maps P to B and Q to A, and then every scorable
/// frame is wrong (2 s + 1 s confusion, 1 s miss over 4 s = 100 %). Masking first (as
/// pyannote.metrics does) leaves P = 4-6 and Q = 14-15, maps P to A and Q to B, and only the
/// missed second 15-16 s remains: 1 s over 4 s = 25 %.
///
/// Second case: reference A 0-10 s, B 5-15 s, hypothesis A 0-10 s. Overlap scored: the
/// hypothesis misses 10 s of 20 s. Overlap skipped (5-10 s cut): A 0-5 s and B 10-15 s
/// remain, the hypothesis covers only A, so 5 s of 10 s missed = 50 %.
func runSelfTest() -> Bool {
    func seg(_ speaker: String, _ start: Double, _ end: Double) -> DERSpeakerSegment {
        DERSpeakerSegment(speaker: speaker, start: start, end: end)
    }
    let reference = [seg("A", 0, 10), seg("B", 10, 20)]
    let hypothesis = [seg("P", 4, 6), seg("P", 10, 14), seg("Q", 14, 15)]
    let fluidAudioOrder = DiarizationDER.compute(ref: reference, hyp: hypothesis, collar: 8).der
    let pyannoteOrder = pyannoteOrderDER(reference: reference, hypothesis: hypothesis, collar: 8, skipOverlap: false).der
    let perfect = pyannoteOrderDER(reference: reference, hypothesis: reference, collar: 0.25, skipOverlap: true).der
    print(
        "map-then-mask DER \(fmt(fluidAudioOrder * 100))% (expected 100), mask-then-map DER \(fmt(pyannoteOrder * 100))% (expected 25), identical hypothesis \(fmt(perfect * 100))% (expected 0)"
    )

    let overlapping = [seg("A", 0, 10), seg("B", 5, 15)]
    let overlapScored = pyannoteOrderDER(reference: overlapping, hypothesis: [seg("A", 0, 10)], collar: 0, skipOverlap: false)
    let overlapSkipped = pyannoteOrderDER(reference: overlapping, hypothesis: [seg("A", 0, 10)], collar: 0, skipOverlap: true)
    print(
        "overlap scored: miss \(fmt(overlapScored.miss, 2)) s of \(fmt(overlapScored.totalRefSpeech, 2)) s (expected 10 of 20); overlap skipped: DER \(fmt(overlapSkipped.der * 100))% over \(fmt(overlapSkipped.totalRefSpeech, 2)) s (expected 50 over 10)"
    )

    return abs(fluidAudioOrder - 1) < 0.01 && abs(pyannoteOrder - 0.25) < 0.01 && perfect < 0.01
        && abs(overlapScored.miss - 10) < 0.05 && abs(overlapScored.totalRefSpeech - 20) < 0.05
        && abs(overlapSkipped.der - 0.5) < 0.01 && abs(overlapSkipped.totalRefSpeech - 10) < 0.05
}
