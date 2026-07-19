import Foundation

/// Tracks how long each hotkey source's key has been held, so `.hybrid`
/// mode (M32) can tell a brief tap from a hold.
///
/// Kept separate from the pure `HotkeyIntentMapper` — this class owns the
/// one side effect (reading elapsed time) and the one piece of state
/// (per-source press-start time), so the mapper itself stays a pure
/// function of an already-computed duration. `now` is injectable so tests
/// don't depend on real elapsed wall-clock time.
@MainActor final class HotkeyPressTracker {
    private var pressStartedAt: [HotkeySource: TimeInterval] = [:]
    private let now: () -> TimeInterval

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    /// Call once per edge, before mapping it to an intent via
    /// `HotkeyIntentMapper`. Records the press-start time on `.down` and
    /// returns 0; returns the elapsed hold duration on `.up` (0 if no
    /// matching `.down` was ever recorded for this source, e.g. a stray up).
    func heldDuration(for source: HotkeySource, edge: HotkeyEdge) -> TimeInterval {
        switch edge {
        case .down:
            pressStartedAt[source] = now()
            return 0
        case .up:
            guard let startedAt = pressStartedAt[source] else { return 0 }
            return now() - startedAt
        }
    }
}
