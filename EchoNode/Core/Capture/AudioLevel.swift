import Foundation

/// Pure math for microphone level metering (HUD waveform).
nonisolated enum AudioLevel {
    /// Root-mean-square amplitude of a sample buffer (0 for an empty buffer).
    static func rms(of samples: some Sequence<Float>) -> Float {
        var sum: Float = 0
        var count = 0
        for sample in samples {
            sum += sample * sample
            count += 1
        }
        guard count > 0 else { return 0 }
        return (sum / Float(count)).squareRoot()
    }

    /// Maps an RMS amplitude onto 0…1 for display, using a dBFS scale so quiet
    /// speech is still visible: -50 dB (near silence) → 0, 0 dB (full scale) → 1.
    static func displayLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        let floor: Float = -50
        return min(1, max(0, (decibels - floor) / -floor))
    }

    /// Asymmetric exponential smoothing for meter animation: rises quickly
    /// (attack) and falls slowly (release) so speech pops but decay is gentle.
    static func smoothed(previous: Float, next: Float, attack: Float = 0.7, release: Float = 0.25) -> Float {
        let coefficient = next > previous ? attack : release
        return previous + (next - previous) * coefficient
    }
}
