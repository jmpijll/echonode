import FluidAudio
import Foundation

/// Transcribes a whole file with Parakeet Ultra from FluidAudio's default model
/// cache (the files the app already uses), the way the app's file transcription does:
/// one call, FluidAudio chunks into ~15 s windows internally.
func runASR(audio: String, out: String) async throws {
    let before = currentFootprintMB()
    let samples = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: audio))
    let seconds = Double(samples.count) / 16000
    print("audio: \(fmt(seconds / 60)) min, \(samples.count) samples, footprint after decode \(fmt(currentFootprintMB())) MB")

    let (manager, loadSeconds) = try await timed { () async throws -> AsrManager in
        let directory = try await AsrModels.download(to: nil, version: .ultra)
        let models = try await AsrModels.load(from: directory, version: .ultra)
        return AsrManager(config: .default, models: models)
    }
    print("model load: \(fmt(loadSeconds)) s, footprint \(fmt(currentFootprintMB())) MB")

    var state = try await TdtDecoderState(decoderLayers: manager.decoderLayerCount)
    let (result, elapsed) = try await timed {
        try await manager.transcribe(samples, decoderState: &state, language: nil)
    }

    // Group SentencePiece tokens into words on the leading-space / "▁" marker.
    var words: [Word] = []
    for timing in result.tokenTimings ?? [] {
        let starts = timing.token.hasPrefix("▁") || timing.token.hasPrefix(" ")
        let piece = timing.token.replacingOccurrences(of: "▁", with: "").trimmingCharacters(in: .whitespaces)
        guard !piece.isEmpty, piece != "<unk>" else { continue }
        if starts || words.isEmpty {
            words.append(Word(text: piece, start: timing.startTime, end: timing.endTime))
        } else {
            words[words.count - 1].text += piece
            words[words.count - 1].end = timing.endTime
        }
    }
    try writeJSON(words, out)
    print("transcribe: \(fmt(elapsed)) s for \(fmt(seconds)) s of audio = \(fmt(seconds / elapsed, 0))x real time")
    print("words: \(words.count) (text length \(result.text.count) chars)")
    print("footprint before \(fmt(before)) MB, peak \(fmt(peakFootprintMB())) MB, now \(fmt(currentFootprintMB())) MB")
}
