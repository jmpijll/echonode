import Foundation

/// Feeds full-prefix previews to background polish. Final recognition still
/// uses the complete recording, so no new audio/word seam reaches the user.
/// Capture and the recovery spool keep their original, independent samples.
@MainActor final class RecordingTranscription {
    private let continuation: AsyncStream<[Float]>.Continuation
    private let task: Task<Void, Never>

    init(
        intervalSamples: Int = 3 * 16000,
        process: @escaping @MainActor ([Float]) async -> Void
    ) {
        let (input, continuation) = AsyncStream<[Float]>.makeStream()
        self.continuation = continuation
        task = Task {
            var samples: [Float] = []
            var previousCount = 0
            for await chunk in input {
                guard !Task.isCancelled else { break }
                samples.append(contentsOf: chunk)
                guard samples.count - previousCount >= intervalSamples else { continue }
                previousCount = samples.count
                await process(samples)
            }
        }
    }

    isolated deinit {
        continuation.finish()
        task.cancel()
    }

    var sampleSink: @Sendable ([Float]) -> Void {
        let continuation = continuation
        return { continuation.yield($0) }
    }

    func cancel() {
        continuation.finish()
        task.cancel()
    }

    func finish() async {
        cancel()
        await task.value
    }
}
