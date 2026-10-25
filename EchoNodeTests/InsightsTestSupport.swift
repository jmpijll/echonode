@testable import EchoNode
import Foundation

/// A clock the test advances by hand.
final class FakeClock {
    var current: Date
    init(_ start: Date) {
        current = start
    }

    func advance(by interval: TimeInterval) {
        current = current.addingTimeInterval(interval)
    }
}

/// Counts what the injected computations were asked to do.
final nonisolated class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var summaryKeys: [HistoryKey] = []
    private var coachKeys: [HistoryKey] = []
    private var offMain = true
    private var cancelledAfterGate: [Bool] = []

    var summaryCount: Int {
        lock.withLock { summaryKeys.count }
    }

    var coachCount: Int {
        lock.withLock { coachKeys.count }
    }

    var summaryRequests: [HistoryKey] {
        lock.withLock { summaryKeys }
    }

    var alwaysRanOffTheMainThread: Bool {
        lock.withLock { offMain }
    }

    /// Passed to the real engine: records where its work actually runs.
    var engineStartedWork: @Sendable () -> Void {
        { [self] in lock.withLock { offMain = offMain && !Thread.isMainThread } }
    }

    /// Whether each computation, once released from its gate, found its task cancelled.
    var cancellationsSeen: [Bool] {
        lock.withLock { cancelledAfterGate }
    }

    func recordCancellation(_ cancelled: Bool) {
        lock.withLock { cancelledAfterGate.append(cancelled) }
    }

    func recordSummary(_ key: HistoryKey) {
        lock.withLock { summaryKeys.append(key) }
    }

    func recordCoach(_ key: HistoryKey) {
        lock.withLock { coachKeys.append(key) }
    }
}

/// Holds computations that ask for a held name until the test lets them through.
actor ComputationGate {
    private var held: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func hold(_ name: String) {
        held.insert(name)
    }

    func wait(_ name: String) async {
        guard held.contains(name) else { return }
        await withCheckedContinuation { waiters[name, default: []].append($0) }
    }

    func release(_ name: String) {
        held.remove(name)
        waiters.removeValue(forKey: name)?.forEach { $0.resume() }
    }
}

/// A sleeper the test fires by hand; records every delay it was asked for.
final nonisolated class Sleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [(id: Int, continuation: CheckedContinuation<Void, Error>)] = []
    private var nextID = 0
    private var requested: [TimeInterval] = []

    var requestedDelays: [TimeInterval] {
        lock.withLock { requested }
    }

    /// Sleeps currently waiting to be fired (cancelled ones are gone).
    var pendingCount: Int {
        lock.withLock { pending.count }
    }

    func sleep(_ delay: TimeInterval) async throws {
        let id = lock.withLock {
            requested.append(delay)
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                register(continuation, id: id)
            }
        } onCancel: {
            lock.withLock {
                if let index = pending.firstIndex(where: { $0.id == id }) {
                    pending.remove(at: index).continuation.resume(throwing: CancellationError())
                }
            }
        }
    }

    private func register(_ continuation: CheckedContinuation<Void, Error>, id: Int) {
        lock.withLock {
            // A cancellation that arrived before this registration already ran
            // `onCancel`, which found nothing to resume.
            if Task.isCancelled {
                continuation.resume(throwing: CancellationError())
            } else {
                pending.append((id, continuation))
            }
        }
    }

    func fire() {
        let waiting = lock.withLock {
            let all = pending
            pending = []
            return all
        }
        waiting.forEach { $0.continuation.resume() }
    }
}
