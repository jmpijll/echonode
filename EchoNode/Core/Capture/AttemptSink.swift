import Synchronization

/// The door between a session's tap and the recording's consumers.
///
/// A session being tried during a recovery starts `.staging`: what it hears is
/// kept here until the attempt is accepted (`adopt` hands it over, in order,
/// ahead of anything newer) or abandoned (`close` throws it away). A running
/// session's door is `.live`. `close` never waits for a callback that is
/// already delivering, so `stop()` doesn't either; whatever that callback goes
/// on to do is bound to its own recording by the spool handle.
final nonisolated class AttemptSink: @unchecked Sendable {
    enum Phase {
        case staging
        case live
        case closed
    }

    private struct State {
        var phase: Phase
        var staged: [Float] = []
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
                state.staged.append(contentsOf: chunk)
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

    /// Hands over what was staged, then goes live. Chunks that arrive while the
    /// hand-over runs join the end of it, so order is kept.
    func adopt() {
        while true {
            let pending = state.withLock { state -> [Float]? in
                guard state.phase == .staging else { return nil }
                if state.staged.isEmpty {
                    state.phase = .live
                    return nil
                }
                defer { state.staged = [] }
                return state.staged
            }
            guard let pending else { return }
            target(pending)
        }
    }

    func close() {
        state.withLock { state in
            state.phase = .closed
            state.staged = []
        }
    }
}
