import ApplicationServices
import Foundation

/// A timed-out write may still have reached the target. Never follow that
/// ambiguous result with paste/Return: doing so can duplicate or submit text.
nonisolated enum AccessibilityWriteResult: Equatable {
    case inserted, unavailable, uncertain

    init(error: AXError, elapsed: Duration, budget: Duration) {
        switch error {
        case .success: self = .inserted
        case .cannotComplete: self = elapsed < budget / 2 ? .unavailable : .uncertain
        default: self = .unavailable
        }
    }
}

/// One synchronous AX operation gets one shared budget, including all of its
/// security/value/selection queries. Unresponsive apps must not multiply the
/// framework's default timeout for each attribute. Timeouts are process-local
/// for a system-wide reference and reference-local otherwise; restore them.
@MainActor struct AccessibilityRequest {
    static let readLimit: Duration = .milliseconds(100)
    static let capabilityLimit: Duration = .seconds(2)
    static let writeLimit: Duration = .seconds(2)

    /// Capability queries cannot consume the setter's budget. Only a reply
    /// well under half that budget is treated as a fast, non-timeout failure.
    static func attemptWrite(
        element: AXUIElement,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        configure: @escaping @MainActor (AXUIElement, Float) -> AXError = AXUIElementSetMessagingTimeout,
        isSettable: (inout DarwinBoolean) -> AXError, set: () -> AXError
    ) -> AccessibilityWriteResult {
        let query = Self(element: element, timeout: capabilityLimit, now: now, configure: configure)
        var settable: DarwinBoolean = false
        guard query.perform({ isSettable(&settable) }) == .success, settable.boolValue else { return .unavailable }
        let start = now()
        let setter = Self(element: element, timeout: writeLimit, now: now, configure: configure)
        let error = setter.perform(set)
        return AccessibilityWriteResult(error: error, elapsed: start.duration(to: now()), budget: writeLimit)
    }

    private let element: AXUIElement
    private let deadline: ContinuousClock.Instant?
    private let now: @MainActor () -> ContinuousClock.Instant
    private let configure: @MainActor (AXUIElement, Float) -> AXError

    init(
        element: AXUIElement, timeout: Duration? = Self.readLimit,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        configure: @escaping @MainActor (AXUIElement, Float) -> AXError = AXUIElementSetMessagingTimeout
    ) {
        self.element = element
        self.now = now
        self.configure = configure
        deadline = timeout.map { now().advanced(by: $0) }
    }

    var hasTimeRemaining: Bool {
        guard let deadline else { return true }
        return now() < deadline
    }

    func perform(_ operation: () -> AXError) -> AXError {
        guard let deadline else { return operation() }
        let remaining = now().duration(to: deadline).components
        let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
        guard seconds > 0 else { return .cannotComplete }
        let configured = configure(element, Float(seconds))
        guard configured == .success else { return configured }
        defer { _ = configure(element, 0) }
        return operation()
    }

    func read(_ attribute: String) -> (error: AXError, value: CFTypeRef?) {
        var value: CFTypeRef?
        let error = perform { AXUIElementCopyAttributeValue(element, attribute as CFString, &value) }
        return (error, value)
    }
}
