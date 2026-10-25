/// `DictationCoordinator`'s ways of abandoning a recording without
/// transcribing it — split out to keep the main file under the
/// file-length ceiling.
extension DictationCoordinator {
    /// Called from the Quit menu item so a recording in progress never
    /// leaves system audio muted after the app exits — discards any captured
    /// audio rather than running the full transcribe/insert pipeline, since
    /// the app is terminating regardless. Safe to call unconditionally: a
    /// no-op when nothing is in progress, and safe even mid-transcription
    /// since `audio.stop()`/`systemAudioMuter.unmute()` are themselves
    /// idempotent (already-stopped/already-unmuted states just no-op).
    func abortIfActive() {
        guard isDictating else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        // Synchronous by necessity (called from Quit) — can't await
        // `streamingBeginTask` the way `endDictation` does, so the begin
        // task itself re-checks `isDictating` after its await and backs out
        // (closing its session, never starting the mic) once this has run.
        streamingBeginTask = nil
        _ = audio.stop()
        systemAudioMuter.unmute()
        clearActiveStreamingSession()
        appState.liveTranscript = ""
        // Hide before the phase transition — otherwise the HUD can
        // briefly re-render its idle content for one frame while still
        // visible, right before `hide()` actually removes it from screen.
        hud.hide()
        appState.transition(to: .idle)
        isDictating = false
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
    /// Only closing a streaming session is deferred; the phase stays
    /// `.recording` until it finishes so a new dictation can't start
    /// underneath the closing session.
    func cancelRecording() {
        guard isDictating, appState.phase == .recording else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        streamingBeginTask = nil
        _ = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        let wasStreaming = activeStreamingEngine != nil
        clearActiveStreamingSession()
        isDictating = false
        hud.hide()
        guard wasStreaming else {
            appState.transition(to: .idle)
            return
        }
        Task {
            await streamingController.abort()
            appState.liveTranscript = ""
            appState.transition(to: .idle)
        }
    }
}
