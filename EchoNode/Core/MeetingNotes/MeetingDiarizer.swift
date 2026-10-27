import FluidAudio
import Foundation

/// Runs offline diarization in isolation, releasing the manager after each file.
actor MeetingDiarizer {
    func diarize(fileURL: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [MeetingSpeakerTurn] {
        try Task.checkCancellation()
        // Voice lock uses this repository in FluidAudio's normal model cache.
        // Load directly: prepareModels() purges that cache on a load failure.
        let directory = DiarizerModels.defaultModelsDirectory().deletingLastPathComponent()
        let models = try await OfflineDiarizerModels.load(from: directory)
        try Task.checkCancellation()
        let manager = OfflineDiarizerManager(config: .default)
        manager.initialize(models: models)
        let audio = try await AudioFileDecoder.decode(fileURL: fileURL)
        try Task.checkCancellation()
        let result = try await manager.process(audio: audio.samples, progressCallback: progress)
        try Task.checkCancellation()
        return result.segments.map {
            MeetingSpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        }
    }
}
