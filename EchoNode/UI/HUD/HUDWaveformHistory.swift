import Foundation

/// Rolling bar levels for the recording pill's waveform, scoped to a single
/// recording session (`recordingStartedAt`).
///
/// Keying the samples by `session` ensures the very first render of a new
/// recording reads all zeros immediately — before any `.onChange` or `.task`
/// runs and without animating down from the previous recording's bars.
nonisolated struct HUDWaveformHistory: Equatable {
    static let defaultBarCount = 24

    let barCount: Int
    private(set) var session: Date?
    private var samples: [Float]

    init(barCount: Int = defaultBarCount, session: Date? = nil) {
        self.barCount = barCount
        self.session = session
        samples = [Float](repeating: 0, count: barCount)
    }

    /// Bar levels for `currentSession`. Returns all zeros immediately if the
    /// session has changed (or is `nil`) even before `append` has been called.
    func levels(for currentSession: Date?) -> [Float] {
        guard let currentSession, session == currentSession else {
            return [Float](repeating: 0, count: barCount)
        }
        return samples
    }

    /// Records a new level sample for `currentSession`, resetting the buffer
    /// first if `currentSession` started a new recording.
    mutating func append(_ level: Float, for currentSession: Date?) {
        guard let currentSession else {
            session = nil
            samples = [Float](repeating: 0, count: barCount)
            return
        }
        if session != currentSession {
            session = currentSession
            samples = [Float](repeating: 0, count: barCount)
        }
        samples.removeFirst()
        samples.append(level)
    }
}
