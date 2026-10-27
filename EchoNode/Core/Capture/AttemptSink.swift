import Synchronization

/// The door between a session's tap and the recording's consumers.
///
/// A session being tried during a recovery starts `.staging`: the door passes
/// nothing on and only counts the samples that arrive (`seen`). Those samples
/// are not buffered here: the session's own accumulator already holds every one
/// of them, in order. When the attempt is accepted, `adopt` replays the
/// accumulator up to the count the door has seen, in slices of at most one
/// second, and then goes `.live`. A sample is counted before it can be
/// replayed and is passed on live only if it arrives after the door went live,
/// so the seam has no gap and no duplicate. When the attempt is abandoned,
/// `close` drops the door and nothing it heard is passed on.
///
/// The lock guards a few integers: nothing is allocated, copied or called out
/// to while it is held, so the audio thread never waits on anything slow.
/// `close` never waits for a callback that is already delivering, so `stop()`
/// doesn't either; whatever that callback goes on to do is bound to its own
/// recording by the spool handle.
final nonisolated class AttemptSink: @unchecked Sendable {
    enum Phase {
        case staging
        case live
        case closed
    }

    /// The most a replay passes on at once (1 s of 16 kHz audio).
    static let handOverChunk = 16000

    private struct State {
        var phase: Phase
        /// Samples delivered while staging.
        var seen = 0
        /// How many of them the replay has passed on.
        var replayed = 0
    }

    private let state: Mutex<State>
    private let target: @Sendable ([Float]) -> Void

    init(target: @escaping @Sendable ([Float]) -> Void, phase: Phase) {
        self.target = target
        state = Mutex(State(phase: phase))
    }

    var sink: @Sendable ([Float]) -> Void {
        { [self] chunk in deliver(chunk) }
    }

    private func deliver(_ chunk: [Float]) {
        let forward = state.withLock { state -> Bool in
            switch state.phase {
            case .staging:
                state.seen += chunk.count
                return false
            case .live:
                return true
            case .closed:
                return false
            }
        }
        if forward {
            target(chunk)
        }
    }

    /// Passes on everything the door has seen so far, oldest first, then goes
    /// live. `accumulated` returns a copy of a range of the session's own
    /// accumulator; it runs outside the lock. Samples that arrive while the
    /// replay runs are replayed too, so none is lost or passed on twice.
    func adopt(replaying accumulated: (Range<Int>) -> [Float]) {
        while true {
            let next = state.withLock { state -> Range<Int>? in
                guard state.phase == .staging else { return nil }
                if state.replayed == state.seen {
                    state.phase = .live
                    return nil
                }
                return state.replayed ..< min(state.seen, state.replayed + Self.handOverChunk)
            }
            guard let next else { return }
            target(accumulated(next))
            state.withLock { state in
                if state.phase == .staging {
                    state.replayed = next.upperBound
                }
            }
        }
    }

    /// Whether the door has gone live; for tests.
    var isLiveForTesting: Bool {
        state.withLock { $0.phase == .live }
    }

    func close() {
        state.withLock { $0.phase = .closed }
    }
}
