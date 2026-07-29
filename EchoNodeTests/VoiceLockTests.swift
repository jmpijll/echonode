@testable import EchoNode
import Testing

struct VoiceLockTests {
    @Test func distanceAtThresholdIsAMatch() {
        #expect(VoiceLock.isMatch(distance: VoiceLock.matchThreshold))
    }

    @Test func distanceBelowThresholdIsAMatch() {
        #expect(VoiceLock.isMatch(distance: VoiceLock.matchThreshold - 0.01))
    }

    @Test func distanceAboveThresholdIsNotAMatch() {
        #expect(!VoiceLock.isMatch(distance: VoiceLock.matchThreshold + 0.01))
    }

    @Test func identicalEmbeddingsHaveZeroDistance() {
        let embedding: [Float] = [0.6, 0.8, 0, 0]
        #expect(VoiceLock.distance(embedding, embedding) == 0)
    }

    @Test func orthogonalEmbeddingsAreNotAMatch() {
        let first: [Float] = [1, 0]
        let second: [Float] = [0, 1]
        #expect(!VoiceLock.isMatch(distance: VoiceLock.distance(first, second)))
    }
}
