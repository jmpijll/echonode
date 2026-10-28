import Foundation

/// One session lease per engine instance, shared by live dictation and batch
/// callers. Actor isolation alone cannot protect an entire begin/feed/finish
/// operation because engine methods suspend and are reentrant.
@MainActor final class EngineSessionGate {
    private final class Entry {
        weak var engine: (any StreamingTranscriptionEngine)?
        let gate = EngineSessionGate()

        init(engine: any StreamingTranscriptionEngine) {
            self.engine = engine
        }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]

    static func shared(for engine: any StreamingTranscriptionEngine) -> EngineSessionGate {
        entries = entries.filter { $0.value.engine != nil }
        let key = ObjectIdentifier(engine)
        if let entry = entries[key] {
            return entry.gate
        }
        let entry = Entry(engine: engine)
        entries[key] = entry
        return entry.gate
    }

    var onIdle: (() -> Void)?
    private var owner: UUID?
    private var waiters: [(id: UUID, continuation: CheckedContinuation<UUID, Error>)] = []
    var waitingCount: Int {
        waiters.count
    }

    var isInUse: Bool {
        owner != nil
    }

    func acquire() async throws -> UUID {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if owner == nil {
                    owner = id
                    continuation.resume(returning: id)
                } else {
                    waiters.append((id, continuation))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.withdraw(id) }
        }
    }

    private func withdraw(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    func release(_ id: UUID) {
        guard owner == id else { return }
        owner = nil
        guard !waiters.isEmpty else {
            onIdle?()
            return
        }
        let next = waiters.removeFirst()
        owner = next.id
        next.continuation.resume(returning: next.id)
    }
}
