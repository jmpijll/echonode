import Foundation

/// Waiters share a load without sharing cancellation. Withdrawing the last
/// waiter notifies ModelManager before returning; the SDK task need not finish.
@MainActor final class ModelPreparation {
    struct Policy {
        var clock: any Clock<Duration> = ContinuousClock()
        var inactivityTimeout: Duration = .seconds(600)
    }

    let id = UUID()
    let previousStatus: ModelStatus
    let previouslyFailedWithFiles: Bool
    var task: Task<Void, Never>?
    var onAbandoned: (() -> Void)?
    private let deadline: AutoStopTimer
    private let inactivityTimeout: Duration
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var result: Bool?
    var waiterCount: Int {
        waiters.count
    }

    init(previousStatus: ModelStatus, previouslyFailedWithFiles: Bool, policy: Policy = Policy()) {
        deadline = AutoStopTimer(clock: policy.clock)
        inactivityTimeout = policy.inactivityTimeout
        self.previousStatus = previousStatus
        self.previouslyFailedWithFiles = previouslyFailedWithFiles
    }

    func armDeadline() {
        deadline.schedule(after: inactivityTimeout) { [weak self] in self?.onAbandoned?() }
    }

    func wait() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    if waiters.isEmpty, result == nil {
                        onAbandoned?()
                    }
                    continuation.resume(returning: false)
                } else if let result {
                    continuation.resume(returning: result)
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.withdraw(id) }
        }
    }

    private func withdraw(_ id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        if waiters.isEmpty {
            onAbandoned?()
        }
        waiter.resume(returning: false)
    }

    func finish(_ result: Bool) {
        deadline.cancel()
        self.result = result
        let pending = waiters.values
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: result)
        }
    }

    func cancel() {
        task?.cancel()
        finish(false)
    }
}
