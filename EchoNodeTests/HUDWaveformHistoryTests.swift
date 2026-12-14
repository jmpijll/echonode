@testable import EchoNode
import Foundation
import Testing

struct HUDWaveformHistoryTests {
    @Test func newRecordingSessionImmediatelyReadsAllZerosBeforeFirstSample() {
        var history = HUDWaveformHistory(barCount: 6)
        let firstRecording = Date(timeIntervalSince1970: 100)
        let secondRecording = Date(timeIntervalSince1970: 200)

        for level: Float in [0.2, 0.5, 0.9, 0.7] {
            history.append(level, for: firstRecording)
        }
        #expect(history.levels(for: firstRecording) == [0, 0, 0.2, 0.5, 0.9, 0.7])

        // Switching to a new recording session yields all zeros immediately on the first read.
        #expect(history.levels(for: secondRecording) == [0, 0, 0, 0, 0, 0])

        // The first sample of the new recording builds on a zeroed buffer with no tail from the previous session.
        history.append(0.4, for: secondRecording)
        #expect(history.levels(for: secondRecording) == [0, 0, 0, 0, 0, 0.4])
    }

    @Test func nilSessionReadsAllZerosAndClearsHistoryOnAppend() {
        var history = HUDWaveformHistory(barCount: 4)
        let recording = Date(timeIntervalSince1970: 300)

        history.append(0.8, for: recording)
        #expect(history.levels(for: recording) == [0, 0, 0, 0.8])
        #expect(history.levels(for: nil) == [0, 0, 0, 0])

        history.append(0.1, for: nil)
        #expect(history.session == nil)
        #expect(history.levels(for: recording) == [0, 0, 0, 0])
    }
}
