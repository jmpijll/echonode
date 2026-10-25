@testable import EchoNode
import Foundation
import Testing

/// A clock that only moves when a test says so.
final class ManualClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Instant, rhs: Instant) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var sleepers: [Sleeper] = []
    private var cancelledBeforeRegistration: Set<UUID> = []

    var now: Instant {
        lock.withLock { current }
    }

    var minimumResolution: Duration {
        .zero
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        enum Registration { case due, cancelled, suspended }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Registration and the cancelled-before-registration check share one lock hold.
                let registration = lock.withLock { () -> Registration in
                    if cancelledBeforeRegistration.remove(id) != nil {
                        return .cancelled
                    }
                    if deadline <= current {
                        return .due
                    }
                    sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .suspended
                }
                switch registration {
                case .due: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .suspended: break
                }
            }
        } onCancel: {
            let sleeper = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else {
                    cancelledBeforeRegistration.insert(id)
                    return nil
                }
                return sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// True once at least one task is suspended in `sleep`.
    var hasSleepers: Bool {
        lock.withLock { !sleepers.isEmpty }
    }

    func advance(by duration: Duration) {
        let due = lock.withLock {
            current = current.advanced(by: duration)
            let due = sleepers.filter { $0.deadline <= current }
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        for sleeper in due {
            sleeper.continuation.resume()
        }
    }
}

@MainActor
struct AutoStopTimerTests {
    /// Lets the scheduled task reach its sleep before the clock is advanced.
    private func waitForSleeper(_ clock: ManualClock) async {
        while !clock.hasSleepers {
            await Task.yield()
        }
    }

    /// The handler stands in for `endDictation()`: it cancels the timer
    /// (its first act in the real code), then awaits the transcription work
    /// and records whether that work ran cancelled.
    @Test func theDeadlineRunsTheStopOnceAndItsWorkIsNotCancelled() async {
        let clock = ManualClock()
        let timer = AutoStopTimer(clock: clock)
        var fired = 0
        var cancelledDuringWork: Bool?
        var finished = false

        timer.schedule(after: .seconds(20 * 60)) {
            fired += 1
            timer.cancel()
            await Task.yield()
            cancelledDuringWork = Task.isCancelled
            finished = true
        }
        await waitForSleeper(clock)
        clock.advance(by: .seconds(20 * 60))
        while !finished {
            await Task.yield()
        }

        #expect(fired == 1)
        #expect(cancelledDuringWork == false)
    }

    @Test func aSleepCancelledBeforeItRegistersThrowsInsteadOfWaiting() async {
        let clock = ManualClock()
        let sleeper = Task {
            // Cancelled before it first runs, so the handler fires ahead of registration.
            try await clock.sleep(for: .seconds(60))
        }
        sleeper.cancel()
        let result = await sleeper.result

        #expect(throws: CancellationError.self) { try result.get() }
        #expect(!clock.hasSleepers)
        clock.advance(by: .seconds(120))
        #expect(!clock.hasSleepers)
    }

    @Test func stoppingBeforeTheDeadlineMeansItNeverFires() async {
        let clock = ManualClock()
        let timer = AutoStopTimer(clock: clock)
        var fired = 0

        timer.schedule(after: .seconds(60)) { fired += 1 }
        await waitForSleeper(clock)
        timer.cancel()
        clock.advance(by: .seconds(120))
        await Task.yield()

        #expect(fired == 0)
    }

    @Test func rescheduleReplacesThePreviousDeadline() async {
        let clock = ManualClock()
        let timer = AutoStopTimer(clock: clock)
        var fired: [String] = []
        var done = false

        timer.schedule(after: .seconds(60)) { fired.append("first") }
        timer.schedule(after: .seconds(60)) {
            fired.append("second")
            done = true
        }
        await waitForSleeper(clock)
        clock.advance(by: .seconds(60))
        while !done {
            await Task.yield()
        }

        #expect(fired == ["second"])
    }
}
