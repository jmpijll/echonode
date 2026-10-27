import Synchronization

/// The door between a session's tap and the recording's consumers.
///
/// A session being tried during a recovery starts `.staging`: what it hears is
/// kept here until the attempt is accepted (`adopt` hands it over, in order,
/// ahead of anything newer) or abandoned (`close` throws it away). A running
/// session's door is `.live`. `close` never waits for a callback that is
/// already delivering, so `stop()` doesn't either; whatever that callback goes
/// on to do is bound to its own recording by the spool handle.
///
/// Staging is a fixed ring allocated once, up front, so the audio thread never
/// allocates (or reallocates) while it holds the lock. It keeps the most recent
/// `stagingCapacity` samples (5 s of 16 kHz audio by default): an attempt that
/// stays pending longer is far past the recovery deadline's intent, its oldest
/// audio is dropped and counted, and the hand-over reports the count. Only the
/// live consumer and the crash-recovery spool miss that audio; the recording
/// itself keeps every sample in the session's own accumulator.
final nonisolated class AttemptSink: @unchecked Sendable {
    enum Phase {
        case staging
        case live
        case closed
    }

    /// 5 s of the 16 kHz audio every session delivers.
    static let defaultStagingCapacity = 5 * 16000
    /// The most a hand-over passes on at once (1 s), so adopting never offers
    /// the spool more than a small slice of its capacity in one go.
    static let handOverChunk = 16000

    private struct State {
        var phase: Phase
        var head = 0
        var held = 0
        var dropped = 0
    }

    private let state: Mutex<State>
    private let target: @Sendable ([Float]) -> Void
    private let capacity: Int
    /// Owned by this object, written and read only under `state`'s lock;
    /// `nil` for a door that starts live and never stages.
    private let ring: UnsafeMutablePointer<Float>?

    init(target: @escaping @Sendable ([Float]) -> Void, phase: Phase, stagingCapacity: Int = AttemptSink.defaultStagingCapacity) {
        self.target = target
        capacity = phase == .staging ? max(1, stagingCapacity) : 0
        ring = phase == .staging ? .allocate(capacity: max(1, stagingCapacity)) : nil
        state = Mutex(State(phase: phase))
    }

    deinit {
        ring?.deallocate()
    }

    var sink: @Sendable ([Float]) -> Void {
        { [self] chunk in deliver(chunk) }
    }

    /// Where staging keeps its samples, fixed for the door's life; for tests.
    var stagingStorage: UnsafeRawPointer? {
        ring.map { UnsafeRawPointer($0) }
    }

    /// How many samples staging holds right now; for tests.
    var stagedCount: Int {
        state.withLock { $0.held }
    }

    private func deliver(_ chunk: [Float]) {
        let forward = state.withLock { state -> Bool in
            switch state.phase {
            case .staging:
                stage(chunk, in: &state)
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

    /// Copies into the ring, dropping the oldest samples to make room. Called
    /// with the lock held; never allocates.
    private func stage(_ chunk: [Float], in state: inout State) {
        guard let ring, !chunk.isEmpty else { return }
        chunk.withUnsafeBufferPointer { source in
            var incoming = source[...]
            if incoming.count >= capacity {
                state.dropped += state.held + incoming.count - capacity
                incoming = incoming.suffix(capacity)
                state.head = 0
                state.held = 0
            } else if state.held + incoming.count > capacity {
                let overflow = state.held + incoming.count - capacity
                state.head = (state.head + overflow) % capacity
                state.held -= overflow
                state.dropped += overflow
            }
            var write = (state.head + state.held) % capacity
            for sample in incoming {
                ring[write] = sample
                write += 1
                if write == capacity {
                    write = 0
                }
            }
            state.held += incoming.count
        }
    }

    /// Hands over what was staged, in order and in slices of at most
    /// `handOverChunk`, then goes live. Chunks that arrive while the hand-over
    /// runs join the end of it, so order is kept. Returns how many of the
    /// oldest samples staging had to drop.
    @discardableResult
    func adopt() -> Int {
        while true {
            let pending = state.withLock { state -> (samples: [Float], dropped: Int)? in
                guard state.phase == .staging, let ring else { return nil }
                if state.held == 0 {
                    state.phase = .live
                    return nil
                }
                let take = min(state.held, Self.handOverChunk)
                let samples = [Float](unsafeUninitializedCapacity: take) { buffer, initialized in
                    for index in 0 ..< take {
                        buffer[index] = ring[(state.head + index) % capacity]
                    }
                    initialized = take
                }
                state.head = (state.head + take) % capacity
                state.held -= take
                return (samples, state.dropped)
            }
            guard let pending else { return state.withLock { $0.dropped } }
            target(pending.samples)
        }
    }

    func close() {
        state.withLock { state in
            state.phase = .closed
            state.head = 0
            state.held = 0
        }
    }
}
