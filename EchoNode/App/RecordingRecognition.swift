import Foundation

/// A completed preview can replace final inference only when the final VAD
/// hands it exactly the same PCM. No text stability guess or audio seam is
/// allowed to substitute for the authoritative whole-clip recognition path.
nonisolated struct RecordingRecognition {
    let samples: [Float]
    let language: DictationLanguage
    let engine: TranscriptionEngineKind
    let transcript: Transcript

    func matching(_ finalSamples: [Float], language: DictationLanguage, engine: TranscriptionEngineKind) -> Transcript? {
        guard self.language == language, self.engine == engine, samples.count == finalSamples.count else { return nil }
        let identical = samples.withUnsafeBytes { previous in
            finalSamples.withUnsafeBytes { previous.elementsEqual($0) }
        }
        return identical ? transcript : nil
    }
}
