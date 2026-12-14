import Foundation
import Synchronization

/// The file names folder sweeps in flight have to leave alone.
///
/// A dictation recorded while History is being cleared gets a row that survives
/// the clear, but its file can reach the disk before the sweep has finished
/// listing the folder — and a sweep that unlinked it would leave the row
/// pointing at nothing. Every sweep registers a set of its own; every encode
/// reserves the names it will write (synchronously, on the main actor, before
/// it starts writing) in all sets registered at that moment; and a sweep asks
/// `protects(_:for:)` about each file immediately before it unlinks it.
///
/// Each sweep reads only its own set, so it protects only the recordings that
/// started after it did: a later sweep still deletes a recording that an
/// earlier, paused sweep had reserved. A finished sweep discards its set.
final nonisolated class PurgeExclusions: Sendable {
    private struct State {
        var sets: [UUID: Set<String>] = [:]
    }

    private let state = Mutex(State())

    /// Starts a sweep; the token identifies its set.
    func register() -> UUID {
        let token = UUID()
        state.withLock { $0.sets[token] = [] }
        return token
    }

    func unregister(_ token: UUID) {
        state.withLock { $0.sets[token] = nil }
    }

    /// Reserves every name an encode is about to write — the recording itself
    /// and the `.part` file it is built under — in every sweep in flight.
    func protect(_ names: String...) {
        state.withLock { state in
            for token in state.sets.keys {
                state.sets[token]?.formUnion(names)
            }
        }
    }

    /// Whether the sweep `token` must leave `name` alone. Only that sweep's own
    /// reservations count.
    func protects(_ name: String, for token: UUID) -> Bool {
        state.withLock { $0.sets[token]?.contains(name) ?? false }
    }
}
