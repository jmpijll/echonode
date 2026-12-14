import Foundation

/// Whole-prefix previews prepare polish without introducing an audio seam.
/// Capture's accumulator/spool remain authoritative. If inference falls behind,
/// process the newest prefix once instead of decoding every queued snapshot.
@MainActor final class RecordingTranscription {
    /// Chunks held while the main actor is too busy to drain the input. The
    /// tap thread yields synchronously, so without a bound a stalled consumer
    /// (a long polish call, a debugger pause) could accumulate unbounded PCM
    /// copies. The default keeps the eight most recent unread chunks; the
    /// initialiser clamps the limit to one, because `.bufferingNewest(0)`
    /// means unbounded rather than "keep nothing". Newest wins: the preview
    /// may lose an old chunk, but it can never grow without limit, and a
    /// dropped chunk makes the preview differ from the authoritative capture
    /// audio, so the final path simply decodes the real clip instead of reusing it.
    private static let defaultBacklogLimit = 8

    private let continuation: AsyncStream<[Float]>.Continuation
    private let intervalSamples: Int
    private let process: @MainActor ([Float]) async -> Void
    private var inputTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var samples: [Float] = []
    private var previousCount = 0
    private var isCancelled = false
    private var isFinishing = false

    #if DEBUG
        var receivedSampleCount: Int {
            samples.count
        }
    #endif

    init(
        intervalSamples: Int = 16000, backlogLimit: Int = defaultBacklogLimit,
        process: @escaping @MainActor ([Float]) async -> Void
    ) {
        // `.bufferingNewest(0)` means unbounded, so clamp the hard floor to one
        // unread chunk — never an unbounded queue.
        let (input, continuation) = AsyncStream<[Float]>.makeStream(
            bufferingPolicy: .bufferingNewest(max(1, backlogLimit))
        )
        self.continuation = continuation
        self.intervalSamples = intervalSamples
        self.process = process
        inputTask = Task { [weak self] in
            for await chunk in input {
                guard let self, !Task.isCancelled, !isCancelled, !isFinishing else { break }
                samples.append(contentsOf: chunk)
                if samples.count - previousCount >= intervalSamples, workTask == nil {
                    workTask = Task { [weak self] in
                        guard let self else { return }
                        await processAvailable()
                    }
                }
            }
        }
    }

    isolated deinit {
        continuation.finish()
        inputTask?.cancel()
        workTask?.cancel()
    }

    private func processAvailable() async {
        while !isCancelled, !isFinishing, !Task.isCancelled, samples.count - previousCount >= intervalSamples {
            let snapshot = samples
            previousCount = snapshot.count
            await process(snapshot)
        }
        workTask = nil
    }

    var sampleSink: @Sendable ([Float]) -> Void {
        let continuation = continuation
        return { continuation.yield($0) }
    }

    func cancel() {
        isCancelled = true
        continuation.finish()
        inputTask?.cancel()
        workTask?.cancel()
    }

    func finish() async {
        isFinishing = true
        let input = inputTask
        let work = workTask
        continuation.finish()
        input?.cancel()
        await input?.value
        await work?.value
    }
}
