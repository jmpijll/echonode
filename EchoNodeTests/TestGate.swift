import Foundation

/// A reusable rendezvous for tests: `arrive()` suspends until `open()`, and
/// `waitUntilArrived()` returns only once the code under test has actually
/// reached the gate. Both sides await continuations, so a test never has to
/// guess with `Task.yield()` how many hops a callback needs.
actor TestGate {
    private var arrived = false
    private var isOpen = false
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private var openings: [CheckedContinuation<Void, Never>] = []

    /// Suspends until the gate is opened; returns immediately after `open()`.
    func arrive() async {
        arrived = true
        let waiting = arrivals
        arrivals.removeAll()
        for continuation in waiting {
            continuation.resume()
        }
        guard !isOpen else { return }
        await withCheckedContinuation { openings.append($0) }
    }

    /// Returns once something has called `arrive()`.
    func waitUntilArrived() async {
        guard !arrived else { return }
        await withCheckedContinuation { arrivals.append($0) }
    }

    /// Lets every current and future `arrive()` through.
    func open() {
        isOpen = true
        let waiting = openings
        openings.removeAll()
        for continuation in waiting {
            continuation.resume()
        }
    }
}
