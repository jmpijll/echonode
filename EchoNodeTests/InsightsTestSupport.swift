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

    func recordSummary(_ key: HistoryKey) {
        lock.withLock { summaryKeys.append(key) }
    }

    func recordCoach(_ key: HistoryKey) {
        lock.withLock { coachKeys.append(key) }
    }
}
