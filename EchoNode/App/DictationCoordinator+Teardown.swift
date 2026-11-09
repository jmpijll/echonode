/// `DictationCoordinator`'s ways of abandoning a recording without
/// transcribing it.
extension DictationCoordinator {
    func stopCaptureForRelease() -> [Float] {
        #if DEBUG
            let captureInterval = LatencySignposts.begin(.captureStop)
        #endif
        autoStopTimer.cancel()
        cancelGate.end()
        #if DEBUG
            LatencySignposts.abandonCapture()
        #endif
        let samples = audio.stop()
        finishStreamingInput()
        #if DEBUG
            LatencySignposts.end(.captureStop, captureInterval)
            let restoreInterval = LatencySignposts.begin(.unmute)
        #endif
        systemAudioMuter.unmute()
        #if DEBUG
            LatencySignposts.end(.unmute, restoreInterval)
        #endif
        soundFeedback.playStop()
        return samples
    }

    /// Called from the Quit menu item so a recording in progress never
    /// leaves system audio muted after the app exits — discards any captured
    /// audio rather than running the full transcribe/insert pipeline, since
    /// the app is terminating regardless. Safe to call unconditionally: a
    /// no-op when nothing is in progress, and safe even mid-transcription
    /// since `audio.stop()`/`systemAudioMuter.unmute()` are themselves
    /// idempotent (already-stopped/already-unmuted states just no-op).
    func abortIfActive() {
        guard isDictating else { return }
        #if DEBUG
            LatencySignposts.abandonCapture()
            LatencySignposts.abandonRelease()
        #endif
        autoStopTimer.cancel()
        cancelGate.end()
        streamingBeginTask?.cancel()
        streamingBeginTask = nil
        streamingController.cancel()
        transcriber.cancelRecordingPreview()
        _ = audio.stop()
        finishStreamingInput()
        systemAudioMuter.unmute()
        clearActiveStreamingSession()
        appState.liveTranscript = ""
        // Hide before the phase transition — otherwise the HUD can
        // briefly re-render its idle content for one frame while still
        // visible, right before `hide()` actually removes it from screen.
        hud.hide()
        appState.transition(to: .idle)
        isDictating = false
        dictationID = nil
        endingDictationID = nil
    }

    /// Starts listening for Esc and the pill's ✕ once the microphone is live.
    func armCancel() {
        cancelGate.begin { [weak self] in self?.cancelRecording() }
    }

    /// Drops the recording in progress: nothing is transcribed, inserted or
    /// filed to History. `audio.stop()` also deletes the crash-recovery
    /// spool, so a cancelled recording is not resurrected at the next launch.
    /// Only reachable while recording — once the audio is being transcribed
    /// there is nothing left to cancel.
    ///
    /// Everything that decides who owns the recording happens synchronously:
    /// `isDictating` flips and capture stops before this returns, so a stop
    /// racing the cancel (hotkey release, auto-stop) finds nothing to end.
    /// Session cleanup is generation-owned and never holds the reservation.
    func cancelRecording() {
        guard isDictating, appState.phase == .recording, endingDictationID == nil else { return }
        #if DEBUG
            LatencySignposts.abandonCapture()
            LatencySignposts.abandonRelease()
        #endif
        autoStopTimer.cancel()
        cancelGate.end()
        streamingBeginTask?.cancel()
        streamingBeginTask = nil
        _ = audio.stop()
        finishStreamingInput()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        streamingController.cancel()
        transcriber.cancelRecordingPreview()
        clearActiveStreamingSession()
        isDictating = false
        dictationID = nil
        hud.hide()
        appState.transition(to: .idle)
    }
}
