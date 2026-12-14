import Synchronization

/// The file names folder sweeps in flight have to leave alone.
///
/// A dictation recorded while History is being cleared gets a row that survives
/// the clear, but its file can reach the disk before the sweep has finished
/// listing the folder — and a sweep that unlinked it would leave the row
/// pointing at nothing. Every sweep registers a set of its own; every encode
/// reserves its file name (synchronously, on the main actor, before it starts
/// writing) in all registered sets; and the sweep asks `protects` immediately
/// before it unlinks a file. A finished sweep discards its set.
final nonisolated class PurgeExclusions: Sendable {
    private struct State {
        var nextID = 0
        var sets: [Int: Set<String>] = [:]
    }

    private let state = Mutex(State())

    /// Starts a sweep; returns the token that ends it.
    func register() -> Int {
        state.withLock { state in
            let id = state.nextID
            state.nextID += 1
            state.sets[id] = []
            return id
        }
    }

    func unregister(_ id: Int) {
        state.withLock { $0.sets[id] = nil }
    }

    /// Reserves `name` in every sweep in flight.
    func protect(_ name: String) {
        state.withLock { state in
            for id in state.sets.keys {
                state.sets[id]?.insert(name)
            }
        }
    }

    func protects(_ name: String) -> Bool {
        state.withLock { state in
            state.sets.values.contains { $0.contains(name) }
        }
    }
}
