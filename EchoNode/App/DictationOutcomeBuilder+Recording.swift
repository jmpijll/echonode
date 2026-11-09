import Foundation

extension DictationOutcomeBuilder {
    /// Real-time previews are confined to the measured Ultra/Keep my words
    /// path. The final whole-recording decode and all other engines retain
    /// their existing accuracy, confidence and vocabulary behavior.
    func beginRecordingPreview(
        engine: TranscriptionEngineKind, language: DictationLanguage,
        intensity: CleanupIntensity, bundleID: String?
    ) -> (@Sendable ([Float]) -> Void)? {
        cancelRecordingPreview()
        guard engine == .parakeetUltra, !settings.vocabularyBoostingEnabled,
              let cache = enhancer.makeRecordingPolish(intensity: intensity, bundleID: bundleID)
        else { return nil }
        recordingPolish = cache
        let whisperMode = settings.whisperModeEnabled
        let preview = RecordingTranscription { [weak self] samples in
            guard let self else { return }
            do {
                guard let speech = await SpeechTrimming.trimmedSpeech(in: samples, using: vad, whisperMode: whisperMode),
                      speech.count >= SpeechTrimming.minimumTranscribableSamples else { return }
                try Task.checkCancellation()
                let transcript = try await modelManager.transcribe(speech, language: language, using: engine)
                try Task.checkCancellation()
                recordingRecognition = RecordingRecognition(samples: speech, language: language, engine: engine, transcript: transcript)
                let resolution = DictationResolution(
                    language: language, intensity: intensity, fieldContext: polishContext(for: recordingField), bundleID: bundleID
                )
                enhancer.prepareRecordingPolish(cache, transcript: withDetectedLanguage(transcript), resolution: resolution)
            } catch {
                if !Task.isCancelled {
                    Log.asr.notice("Recording preview unavailable; final recognition will use the complete audio")
                }
            }
        }
        recordingPreview = preview
        return preview.sampleSink
    }

    /// Called after capture starts. Pinning reads no text; the existing secure
    /// field checks are repeated immediately before a background model call.
    func pinRecordingContext(_ destination: InsertionDestination) {
        guard recordingPreview != nil else { return }
        recordingField = contextReader.pin(destination)
    }

    func finishRecordingPreview() async -> (polish: RecordingPolish?, recognition: RecordingRecognition?) {
        let preview = recordingPreview
        let cache = recordingPolish
        #if DEBUG
            let interval = preview == nil ? nil : LatencySignposts.begin(.engine)
        #endif
        await preview?.finish()
        #if DEBUG
            if let interval {
                LatencySignposts.end(.engine, interval)
            }
        #endif
        guard recordingPreview === preview else {
            cache?.cancel()
            return (nil, nil)
        }
        let recognition = recordingRecognition
        recordingRecognition = nil
        recordingPreview = nil
        recordingPolish = nil
        recordingField = nil
        return (cache, recognition)
    }

    func cancelRecordingPreview() {
        recordingRecognition = nil
        recordingPreview?.cancel()
        recordingPolish?.cancel()
        recordingPreview = nil
        recordingPolish = nil
        recordingField = nil
    }
}
