import Foundation

extension DictationCoordinator {
    /// Capture immediately; the stream retains early chunks until the engine
    /// has prepared and consumes them in order.
    func beginStreamingCapture(language: DictationLanguage, engine: TranscriptionEngineKind) {
        let (input, continuation) = AsyncStream<[Float]>.makeStream()
        do {
            try audio.start(onSamples: { samples in continuation.yield(samples) })
        } catch {
            continuation.finish()
            handleBeginCaptureFailure(error)
            return
        }
        streamingInput = continuation
        hud.show()
        soundFeedback.playStart()
        systemAudioMuter.mute()
        scheduleAutoStop()
        armCancel()
        prepareStreamingSession(language: language, engine: engine, input: input, continuation: continuation)
    }

    func prepareStreamingSession(
        language: DictationLanguage, engine: TranscriptionEngineKind, input: AsyncStream<[Float]>,
        continuation: AsyncStream<[Float]>.Continuation
    ) {
        let id = dictationID
        streamingBeginTask = Task { [weak self] in
            guard let self else { return }
            do {
                let terms = transcriber.currentVocabularyTerms
                try await streamingController.begin(
                    language: language, terms: terms, includeWordConfidence: settings.uncertainWordsMode.tracksWordConfidence,
                    using: engine, input: input, ownedContinuation: continuation
                )
            } catch {
                guard dictationID == id, isDictating, appState.phase == .recording || appState.phase == .transcribing else { return }
                handleBeginCaptureFailure(error)
            }
        }
    }

    func finishStreamingInput() {
        streamingInput?.finish()
        streamingInput = nil
    }

    func handleBeginCaptureFailure(_ error: Error) {
        #if DEBUG
            LatencySignposts.abandonCapture()
            LatencySignposts.abandonRelease()
        #endif
        autoStopTimer.cancel()
        cancelGate.end()
        _ = audio.stop()
        finishStreamingInput()
        systemAudioMuter.unmute()
        hud.hide()
        dictationID = nil
        endingDictationID = nil
        Log.audio.error("Could not start capture: \(error.localizedDescription, privacy: .public)")
        appState.transition(to: .idle)
        isDictating = false
        clearActiveStreamingSession()
        streamingBeginTask?.cancel()
        streamingBeginTask = nil
        streamingController.cancel()
        transcriber.cancelRecordingPreview()
        // A model that couldn't be prepared is a different problem from a
        // microphone that wouldn't start; say which.
        let message = (error as? TranscriptionError)?.errorDescription ?? CaptureFailureStatus.couldNotStartRecording
        setOutcome(.failed(message))
    }
}
