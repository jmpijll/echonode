@testable import EchoNode
import Testing

/// Equivalence test for the vDSP bulk conversion (audit finding,
/// `docs/AUDIT-2026-07-30.md` §2.1) that replaced `appendSamples`' old
/// per-sample scalar loop. Each expected value below is what the old loop
/// (`(sample * Float(Int16.max)).rounded()` then `Int16(clamping:
/// Int32(scaled))`) actually produced — checked by hand against the old
/// code before it was deleted, not just intuited.
struct AppleSpeechStreamingEngineTests {
    @Test func convertsRepresentativeSamplesExactlyLikeTheOldScalarLoop() {
        let samples: [Float] = [0.0, 1.0, -1.0, 1.0000001, -1.0000001, 0.999969]
        let expected: [Int16] = [0, 32767, -32767, 32767, -32767, 32766]

        #expect(AppleSpeechStreamingTranscriptionEngine.int16Samples(from: samples) == expected)
    }

    @Test func clampsOverflowingSamplesToTheInt16Range() {
        // 1.5 and -1.5 both scale past Int16's range before rounding — the
        // old loop's `Int16(clamping:)` pinned these to max/min, and the new
        // `vDSP.clip` step must do the same.
        let samples: [Float] = [1.5, -1.5]
        let expected: [Int16] = [.max, .min]

        #expect(AppleSpeechStreamingTranscriptionEngine.int16Samples(from: samples) == expected)
    }

    @Test func nonFiniteSamplesClampInsteadOfCrashing() {
        // The old loop trapped on NaN/±infinity (`Int32(scaled)` on a
        // non-finite Float is a fatal error) — a real, deliberate behavior
        // change documented on `int16Samples` itself. Live mic audio is
        // never expected to produce these, so failing open (silence/full
        // scale) instead of crashing is strictly safer, not a regression.
        let samples: [Float] = [Float.nan, Float.infinity, -Float.infinity]

        let converted = AppleSpeechStreamingTranscriptionEngine.int16Samples(from: samples)

        #expect(converted[0] == 0)
        #expect(converted[1] == .max)
        #expect(converted[2] == .min)
    }
}
