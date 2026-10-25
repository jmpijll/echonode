/// Remembers the value built for the most recent key, rebuilding only when
/// the key changes or `invalidate()` is called.
@MainActor
final class LatestValueCache<Key: Equatable, Value> {
    private var entry: (key: Key, value: Value)?
    /// Bumped by `invalidate()` so a build that was already running when it
    /// happened doesn't store a value computed from state that no longer exists.
    private var generation = 0

    func value(for key: Key, build: () async throws -> Value) async rethrows -> Value {
        if let entry, entry.key == key {
            return entry.value
        }
        let startedAt = generation
        let value = try await build()
        if generation == startedAt {
            entry = (key, value)
        }
        return value
    }

    func invalidate() {
        generation += 1
        entry = nil
    }
}
