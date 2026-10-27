import ApplicationServices

/// Whether an element is a password field, as far as Accessibility lets us know.
nonisolated enum SecureVerdict: Equatable {
    case secure
    case notSecure
    /// The role or subrole could not be read as a well-formed string. An
    /// element in this state is treated like a secure one everywhere: nothing
    /// else is read from it.
    case unknown

    /// Only a positively established non-secure field may be read.
    var allowsReading: Bool {
        self == .notSecure
    }
}

/// One string attribute read, reduced to what the verdict needs.
nonisolated enum AXStringRead: Equatable {
    case value(String)
    /// The element has no such attribute (`noValue`, `attributeUnsupported`):
    /// a definite answer, not a failure.
    case absent
    /// Any other error, or a value of the wrong type.
    case failed

    init(error: AXError, value: CFTypeRef?) {
        switch error {
        case .success:
            self = (value as? String).map(AXStringRead.value) ?? .failed
        case .noValue, .attributeUnsupported:
            self = .absent
        default:
            self = .failed
        }
    }
}

/// The rule that decides whether an element may be read, kept apart from the
/// Accessibility calls so it can be tested with every kind of failure.
///
/// A field is secure if its role or its subrole is `AXSecureTextField`. It is
/// safe only if both attributes were read successfully and neither is secure,
/// with one exception: a missing subrole is normal (AppKit's plain text field
/// reports `attributeUnsupported` for it, measured on macOS 27) and counts as
/// not secure. A missing role never does: every element has one, so not being
/// able to read it means we can't tell.
nonisolated enum SecureFieldClassifier {
    static let secureValue = kAXSecureTextFieldSubrole as String

    static func verdict(role: AXStringRead, subrole: AXStringRead) -> SecureVerdict {
        if role == .value(secureValue) || subrole == .value(secureValue) {
            return .secure
        }
        guard case .value = role else { return .unknown }
        switch subrole {
        case .value, .absent: return .notSecure
        case .failed: return .unknown
        }
    }
}
