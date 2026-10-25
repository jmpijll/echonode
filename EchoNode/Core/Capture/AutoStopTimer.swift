import Foundation

/// The one-shot deadline both coordinators arm when a recording starts, so a
/// forgotten toggle-mode recording can't grow the in-memory sample buffer
/// forever. `clock` is injectable so tests reach the deadline without waiting.
@MainActor final class AutoStopTimer {
    private let clock: any Clock<Duration>
    private var task: Task<Void, Never>?

    init(clock: any Clock<Duration> = ContinuousClock()) {
        self.clock = clock
    }

    /// Runs `onFire` once after `duration` unless `cancel()` comes first.
    /// `onFire` is the whole stop-and-transcribe path, which cancels the timer
    /// as its first step; the timer lets go of its task before calling it so
    /// that cancel can't reach the task the transcription is running in.
    func schedule(after duration: Duration, onFire: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task { [weak self, clock] in
            try? await clock.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            task = nil
            await onFire()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
