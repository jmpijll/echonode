@testable import EchoNode
import Testing

struct AppPhaseTests {
    @Test func happyPathIsAllowed() {
        #expect(AppPhase.idle.canTransition(to: .recording))
        #expect(AppPhase.recording.canTransition(to: .transcribing))
        #expect(AppPhase.transcribing.canTransition(to: .inserting))
        #expect(AppPhase.inserting.canTransition(to: .idle))
    }

    @Test func abortsBackToIdleAreAllowed() {
        #expect(AppPhase.recording.canTransition(to: .idle), "cancelled hold must return to idle")
        #expect(AppPhase.transcribing.canTransition(to: .idle), "empty transcript / engine failure must return to idle")
    }

    @Test func transformPathIsAllowed() {
        #expect(AppPhase.idle.canTransition(to: .generating), "a Transform (M16) skips recording, starting straight from idle")
        #expect(AppPhase.generating.canTransition(to: .inserting))
        #expect(AppPhase.generating.canTransition(to: .idle), "nothing selected / model unavailable must return to idle")
    }

    @Test func transformPathNeverCrossesTheRecordingPath() {
        #expect(!AppPhase.recording.canTransition(to: .generating))
        #expect(!AppPhase.transcribing.canTransition(to: .generating))
        #expect(!AppPhase.generating.canTransition(to: .recording))
        #expect(!AppPhase.generating.canTransition(to: .transcribing))
    }

    @Test func fileTranscriptionPathIsAllowed() {
        #expect(AppPhase.idle.canTransition(to: .transcribingFile), "a file transcription (M17) has no recording step")
        #expect(AppPhase.transcribingFile.canTransition(to: .idle), "no insertion step either — result goes to a file/clipboard")
    }

    @Test func fileTranscriptionPathNeverCrossesLiveDictationOrTransforms() {
        #expect(!AppPhase.recording.canTransition(to: .transcribingFile))
        #expect(!AppPhase.transcribing.canTransition(to: .transcribingFile))
        #expect(!AppPhase.generating.canTransition(to: .transcribingFile))
        #expect(!AppPhase.transcribingFile.canTransition(to: .recording))
        #expect(!AppPhase.transcribingFile.canTransition(to: .transcribing))
        #expect(!AppPhase.transcribingFile.canTransition(to: .inserting))
        #expect(!AppPhase.transcribingFile.canTransition(to: .generating))
    }

    @Test(arguments: AppPhase.allCases)
    func selfTransitionsAreRejected(phase: AppPhase) {
        #expect(!phase.canTransition(to: phase))
    }

    @Test func skippingPhasesIsRejected() {
        #expect(!AppPhase.idle.canTransition(to: .transcribing))
        #expect(!AppPhase.idle.canTransition(to: .inserting))
        #expect(!AppPhase.recording.canTransition(to: .inserting))
    }

    @Test func movingBackwardsIsRejected() {
        #expect(!AppPhase.transcribing.canTransition(to: .recording))
        #expect(!AppPhase.inserting.canTransition(to: .transcribing))
        #expect(!AppPhase.inserting.canTransition(to: .recording))
    }

    @Test(arguments: AppPhase.allCases)
    func displayNamesAreNonEmpty(phase: AppPhase) {
        #expect(!phase.displayName.isEmpty)
    }

    // MARK: - Low-confidence review detour (M49)

    @Test func lowConfidenceReviewDetourIsAllowed() {
        #expect(AppPhase.transcribing.canTransition(to: .reviewingLowConfidence))
        #expect(AppPhase.reviewingLowConfidence.canTransition(to: .inserting), "confirming review proceeds to insertion")
        #expect(AppPhase.reviewingLowConfidence.canTransition(to: .idle), "discarding review skips insertion")
    }

    @Test func lowConfidenceReviewIsUnreachableFromOtherPaths() {
        #expect(!AppPhase.recording.canTransition(to: .reviewingLowConfidence))
        #expect(!AppPhase.generating.canTransition(to: .reviewingLowConfidence))
        #expect(!AppPhase.transcribingFile.canTransition(to: .reviewingLowConfidence))
        #expect(!AppPhase.idle.canTransition(to: .reviewingLowConfidence))
        #expect(!AppPhase.reviewingLowConfidence.canTransition(to: .recording))
        #expect(!AppPhase.reviewingLowConfidence.canTransition(to: .transcribing))
        #expect(!AppPhase.reviewingLowConfidence.canTransition(to: .generating))
    }

    // MARK: - Voice-mismatch review detour (M51)

    @Test func voiceMismatchReviewDetourIsAllowed() {
        #expect(AppPhase.transcribing.canTransition(to: .reviewingVoiceMismatch))
        #expect(AppPhase.reviewingVoiceMismatch.canTransition(to: .inserting), "confirming review proceeds to insertion")
        #expect(AppPhase.reviewingVoiceMismatch.canTransition(to: .idle), "discarding review skips insertion")
    }

    @Test func voiceMismatchReviewIsUnreachableFromOtherPaths() {
        #expect(!AppPhase.recording.canTransition(to: .reviewingVoiceMismatch))
        #expect(!AppPhase.generating.canTransition(to: .reviewingVoiceMismatch))
        #expect(!AppPhase.transcribingFile.canTransition(to: .reviewingVoiceMismatch))
        #expect(!AppPhase.idle.canTransition(to: .reviewingVoiceMismatch))
        #expect(!AppPhase.reviewingVoiceMismatch.canTransition(to: .recording))
        #expect(!AppPhase.reviewingVoiceMismatch.canTransition(to: .transcribing))
        #expect(!AppPhase.reviewingVoiceMismatch.canTransition(to: .generating))
    }

    @Test func voiceMismatchReviewAndLowConfidenceReviewDoNotCrossOver() {
        #expect(!AppPhase.reviewingVoiceMismatch.canTransition(to: .reviewingLowConfidence))
        #expect(!AppPhase.reviewingLowConfidence.canTransition(to: .reviewingVoiceMismatch))
    }

    // MARK: - Cancelling a recording

    @Test func cancellingARecordingReturnsStraightToIdle() {
        #expect(AppPhase.recording.canTransition(to: .idle))
    }

    @Test(arguments: [
        AppPhase.transcribing, .reviewingLowConfidence, .reviewingVoiceMismatch, .inserting, .generating,
        .transcribingFile, .enrollingVoice, .recoveringRecording, .installingUpdate,
    ])
    func nothingPastRecordingEntersTheRecordingPhaseToBeCancelled(phase: AppPhase) {
        #expect(!phase.canTransition(to: .recording))
    }

    @Test func aCancelledRecordingFreesTheMicrophoneForTheExclusivePhases() {
        let state = AppState()
        #expect(state.transition(to: .recording))
        #expect(state.transition(to: .idle))
        #expect(state.transition(to: .enrollingVoice), "the capture slot is free again right after a cancel")
    }
}
