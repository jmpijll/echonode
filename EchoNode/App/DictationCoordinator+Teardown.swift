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
        cancelGate.begin { [weak self] in await self?.cancelRecording() }
    }

    /// Drops the recording in progress: nothing is transcribed, inserted or
    /// filed to History. `audio.stop()` also deletes the crash-recovery
    /// spool, so a cancelled recording is not resurrected at the next launch.
    /// Only reachable while recording — once the audio is being transcribed
    /// there is nothing left to cancel.
    func cancelRecording() async {
        guard isDictating, appState.phase == .recording else { return }
        autoStopTimer.cancel()
        cancelGate.end()
        streamingBeginTask = nil
        _ = audio.stop()
        systemAudioMuter.unmute()
        soundFeedback.playStop()
        let wasStreaming = activeStreamingEngine != nil
        clearActiveStreamingSession()
        // Cleared before the awaits below so a hotkey release cannot also run
        // `endDictation`; the phase stays `.recording` until the session is
        // closed, which keeps a new dictation from starting underneath it.
        isDictating = false
        hud.hide()
        if wasStreaming {
            await streamingController.abort()
        }
        appState.liveTranscript = ""
        appState.transition(to: .idle)
    }
}
