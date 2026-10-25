@testable import EchoNode
import Foundation
import Testing

@MainActor private final class FakeEnrollmentCapture: EnrollmentCapturing {
    private(set) var isCapturing = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var startFails = false

    func start(onSamples _: (@Sendable ([Float]) -> Void)?) throws {
        if startFails {
            throw AudioCaptureError.inputUnavailable
        }
        startCount += 1
        isCapturing = true
    }

    func stop() -> [Float] {
        stopCount += 1
        isCapturing = false
        return [0.1, 0.2]
    }

    /// A capture someone else (a dictation) is already running.
    func beginForeignCapture() {
        isCapturing = true
    }
}

/// A suspension point a test can hold open and release on demand.
@MainActor private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    var holds = false
    var isWaiting: Bool {
        continuation != nil
    }

    func pass() async {
        guard holds else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        holds = false
        continuation?.resume()
        continuation = nil
    }
}

@MainActor private final class FakeSpeakerEmbedding: SpeakerEmbedding {
    var isReady = true
    var result: [Float]? = [1, 2, 3]
    let prepareGate = Gate()
    let embeddingGate = Gate()

    func prepare() async {
        await prepareGate.pass()
        isReady = true
    }

    func embedding(from _: [Float]) async -> [Float]? {
        await embeddingGate.pass()
        return result
    }
}

@MainActor
struct VoiceEnrollmentOwnershipTests {
    private struct Rig {
        let capture = FakeEnrollmentCapture()
        let model = FakeSpeakerEmbedding()
        let store = VoiceEnrollmentStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("enroll-test-\(UUID().uuidString).f32")
        )
        let appState = AppState()
        let recorder: VoiceEnrollmentRecorder

        init() {
            recorder = VoiceEnrollmentRecorder(audio: capture, model: model, store: store, appState: appState)
        }
    }

    private func isFailed(_ state: VoiceEnrollmentRecorder.State) -> Bool {
        if case .failed = state {
            return true
        }
        return false
    }

    private func isRecording(_ state: VoiceEnrollmentRecorder.State) -> Bool {
        if case .recording = state {
            return true
        }
        return false
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 200 where !condition() {
            await Task.yield()
        }
    }

    // MARK: - Competing starts

    @Test func enrollmentIsRefusedWhileDictationOwnsThePhase() {
        let rig = Rig()
        rig.appState.transition(to: .recording)
        rig.capture.beginForeignCapture()

        rig.recorder.startRecording()

        #expect(isFailed(rig.recorder.state))
        #expect(rig.capture.startCount == 0)
        #expect(rig.appState.phase == .recording, "the dictation's phase is untouched")
    }

    @Test func enrollmentNeverStopsACaptureItDoesNotOwn() {
        let rig = Rig()
        rig.capture.beginForeignCapture()

        rig.recorder.startRecording()
        rig.recorder.cancel()

        #expect(rig.capture.stopCount == 0, "a refused enrollment must not drain someone else's recording")
        #expect(rig.capture.isCapturing)
        #expect(rig.appState.phase == .idle)
    }

    @Test func competingPhaseTransitionsAreRefusedWhileEnrolling() {
        let rig = Rig()
        rig.recorder.startRecording()
        #expect(rig.appState.phase == .enrollingVoice)

        #expect(!rig.appState.transition(to: .recording), "a hotkey press cannot start a capture over the enrollment")
        #expect(!rig.appState.transition(to: .generating))
        #expect(rig.appState.phase.captureReservation == .voiceEnrollment)
        rig.recorder.cancel()
    }

    // MARK: - Terminal paths release the reservation

    @Test func successReleasesThePhaseAndSaves() async {
        let rig = Rig()
        rig.recorder.startRecording()
        await rig.recorder.finishRecording()

        #expect(rig.recorder.state == .succeeded)
        #expect(rig.store.embedding == [1, 2, 3])
        #expect(rig.appState.phase == .idle)
        #expect(rig.capture.stopCount == 1)
    }

    @Test func extractionFailureReleasesThePhaseWithoutSaving() async {
        let rig = Rig()
        rig.model.result = nil
        rig.recorder.startRecording()
        await rig.recorder.finishRecording()

        #expect(isFailed(rig.recorder.state))
        #expect(!rig.store.isEnrolled)
        #expect(rig.appState.phase == .idle)
    }

    @Test func captureStartFailureReleasesThePhase() {
        let rig = Rig()
        rig.capture.startFails = true
        rig.recorder.startRecording()

        #expect(isFailed(rig.recorder.state))
        #expect(rig.appState.phase == .idle)
    }

    @Test func dismissalWhileRecordingStopsCaptureOnceAndReleases() async {
        let rig = Rig()
        rig.recorder.startRecording()

        rig.recorder.cancel()
        rig.recorder.cancel()

        #expect(rig.capture.stopCount == 1)
        #expect(rig.appState.phase == .idle)
        await rig.recorder.finishRecording()
        #expect(!rig.store.isEnrolled, "finishing a cancelled session is a no-op")
    }

    @Test func repeatedEnrollmentWorksAfterEveryTerminalPath() async {
        let rig = Rig()
        rig.recorder.startRecording()
        rig.recorder.cancel()
        rig.recorder.startRecording()
        await rig.recorder.finishRecording()
        #expect(rig.recorder.state == .succeeded)

        // The sheet disappearing after success must not disturb the result.
        rig.recorder.cancel()
        rig.model.result = [4, 5, 6]
        rig.recorder.startRecording()
        await rig.recorder.finishRecording()

        #expect(rig.store.embedding == [4, 5, 6])
        #expect(rig.appState.phase == .idle)
    }

    // MARK: - Cancellation invalidates in-flight work

    @Test func cancelDuringModelPreparationNeverSaves() async {
        let rig = Rig()
        rig.model.isReady = false
        rig.model.prepareGate.holds = true
        rig.recorder.startRecording()
        let finishing = Task { await rig.recorder.finishRecording() }
        await waitUntil { rig.model.prepareGate.isWaiting }

        rig.recorder.cancel()
        #expect(rig.appState.phase == .idle)
        rig.model.prepareGate.release()
        await finishing.value

        #expect(!rig.store.isEnrolled)
        #expect(rig.recorder.state == .idle)
    }

    @Test func cancelDuringEmbeddingExtractionNeverSaves() async {
        let rig = Rig()
        rig.model.embeddingGate.holds = true
        rig.recorder.startRecording()
        let finishing = Task { await rig.recorder.finishRecording() }
        await waitUntil { rig.model.embeddingGate.isWaiting }

        rig.recorder.cancel()
        rig.model.embeddingGate.release()
        await finishing.value

        #expect(!rig.store.isEnrolled)
        #expect(rig.recorder.state == .idle)
        #expect(rig.appState.phase == .idle)
    }

    @Test func aCancelledSessionCannotDisturbTheNextOne() async {
        let rig = Rig()
        rig.model.embeddingGate.holds = true
        rig.recorder.startRecording()
        let stale = Task { await rig.recorder.finishRecording() }
        await waitUntil { rig.model.embeddingGate.isWaiting }
        rig.recorder.cancel()

        rig.recorder.startRecording()
        #expect(rig.appState.phase == .enrollingVoice)
        rig.model.embeddingGate.release()
        await stale.value

        #expect(!rig.store.isEnrolled, "the stale session's embedding is discarded")
        #expect(rig.appState.phase == .enrollingVoice, "the new session still owns the phase")
        #expect(isRecording(rig.recorder.state), "the new session keeps recording")
        rig.recorder.cancel()
    }
}
