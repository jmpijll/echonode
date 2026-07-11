@testable import EchoNode
import Testing

struct AudioLevelTests {
    // MARK: - RMS

    @Test func rmsOfEmptyBufferIsZero() {
        #expect(AudioLevel.rms(of: [Float]()) == 0)
    }

    @Test func rmsOfSilenceIsZero() {
        #expect(AudioLevel.rms(of: [Float](repeating: 0, count: 1024)) == 0)
    }

    @Test func rmsOfConstantSignalIsItsMagnitude() {
        let rms = AudioLevel.rms(of: [Float](repeating: 0.5, count: 256))
        #expect(abs(rms - 0.5) < 0.0001)

        let negated = AudioLevel.rms(of: [Float](repeating: -0.5, count: 256))
        #expect(abs(negated - 0.5) < 0.0001)
    }

    // MARK: - Display mapping

    @Test func displayLevelClampsToUnitRange() {
        #expect(AudioLevel.displayLevel(rms: 0) == 0)
        #expect(AudioLevel.displayLevel(rms: 1) == 1)
        #expect(AudioLevel.displayLevel(rms: 2) == 1)
        // Below the -50 dB floor still clamps to zero.
        #expect(AudioLevel.displayLevel(rms: 0.0001) == 0)
    }

    @Test func displayLevelGrowsWithAmplitude() {
        let quiet = AudioLevel.displayLevel(rms: 0.02)
        let loud = AudioLevel.displayLevel(rms: 0.2)
        #expect(quiet > 0)
        #expect(loud > quiet)
        #expect(loud < 1)
    }

    // MARK: - Smoothing

    @Test func smoothingRisesFasterThanItFalls() {
        let risen = AudioLevel.smoothed(previous: 0, next: 1)
        let fallen = AudioLevel.smoothed(previous: 1, next: 0)
        #expect(risen > 1 - fallen)
    }

    @Test func smoothingConvergesToTarget() {
        var value: Float = 0
        for _ in 0 ..< 60 {
            value = AudioLevel.smoothed(previous: value, next: 0.8)
        }
        #expect(abs(value - 0.8) < 0.001)
    }
}
