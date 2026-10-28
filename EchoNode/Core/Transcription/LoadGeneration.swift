import Foundation

/// Actor-local publication fence. Check immediately before assignment, without
/// an intervening await; cancellation and invalidation both discard the load.
nonisolated struct LoadGeneration {
    private(set) var current = UUID()

    mutating func begin() throws -> UUID {
        try Task.checkCancellation()
        invalidate()
        return current
    }

    mutating func invalidate() {
        current = UUID()
    }

    func isCurrent(_ token: UUID) -> Bool {
        current == token
    }

    func check(_ token: UUID) throws {
        try Task.checkCancellation()
        guard isCurrent(token) else { throw CancellationError() }
    }
}
