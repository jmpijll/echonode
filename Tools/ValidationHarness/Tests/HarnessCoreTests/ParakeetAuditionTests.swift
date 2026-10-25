import Foundation
@testable import HarnessCore
import Testing

private func record(_ id: String, wer: Double, transcript: String = "", reference: String = "") -> AuditionRecord {
    AuditionRecord(
        id: id, language: "en", profile: "fleurs", source: "fleurs", category: "fleurs", reference: reference,
        transcript: transcript, wer: wer, elapsedSeconds: 0.1, audioSeconds: 5, error: nil
    )
}

private func report(_ variant: String, _ records: [AuditionRecord]) -> AuditionReport {
    AuditionReport(
        variant: variant, generatedAtISO8601: "", modelDirectory: "", modelBytes: 0, loadSeconds: 0,
        firstTranscriptSeconds: nil, peakFootprintAfterLoadBytes: 0, peakFootprintBytes: 0, maxResidentBytes: 0,
        records: records
    )
}

@Test func aConsistentGapIsNotCalledNoise() {
    var cell = AuditionStats.Cell()
    for index in 0 ..< 60 {
        let base = 0.05 + Double(index % 5) * 0.02
        cell.base.append(base)
        cell.candidate.append(base - 0.03)
    }
    let interval = AuditionStats.interval(cell)
    #expect(AuditionStats.verdict(interval) == "better")
    #expect(abs(interval.mean + 0.03) < 1e-9)
}

@Test func aGapThatChangesSignAcrossItemsIsWithinNoise() {
    var cell = AuditionStats.Cell()
    for index in 0 ..< 40 {
        cell.base.append(0.10)
        cell.candidate.append(index.isMultiple(of: 2) ? 0.04 : 0.17)
    }
    #expect(AuditionStats.verdict(AuditionStats.interval(cell)) == "within noise")
}

@Test func strippingTheUnknownTokenRescoresTheTranscript() {
    let leaked = record("a", wer: 0.5, transcript: "hello <unk> world", reference: "hello world")
    let stripped = report("ultra", [leaked]).strippingUnknownToken().records[0]
    #expect(stripped.transcript == "hello world")
    #expect(stripped.wer == 0)
}
