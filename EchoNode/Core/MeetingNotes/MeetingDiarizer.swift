import FluidAudio
import Foundation

nonisolated enum MeetingDiarizerStorage {
    static func load<T: Sendable>(in appSupport: URL, using loader: @Sendable (URL) async throws -> T) async throws -> T {
        let directory = appSupport.appending(path: "MeetingDiarization", directoryHint: .isDirectory)
        return try await loader(directory)
    }
}

/// Runs offline diarization in isolation, releasing the manager after each file.
actor MeetingDiarizer {
    func diarize(fileURL: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [MeetingSpeakerTurn] {
        try Task.checkCancellation()
        // FluidAudio can purge its repository after a failed load. Keep the
        // meeting download separate from voice lock's repository.
        let models = try await MeetingDiarizerStorage.load(in: ModelStorage.appSupportDirectory) { directory in
            try await OfflineDiarizerModels.load(from: directory)
        }
        try Task.checkCancellation()
        // Preserve EchoNode's pre-0.18.2 speaker assignment policy.
        let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig(exclusiveSegments: true))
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
