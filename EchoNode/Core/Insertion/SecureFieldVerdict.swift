import AppKit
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

/// One boolean attribute read, reduced like `AXStringRead`.
nonisolated enum AXBoolRead: Equatable {
    case value(Bool)
    case absent
    /// Any other error, or a value that is not a CFBoolean.
    case failed

    init(error: AXError, value: CFTypeRef?) {
        switch error {
        case .success:
            if let value, CFGetTypeID(value) == CFBooleanGetTypeID() {
                // Type checked above via CFGetTypeID, so the cast cannot fail.
                // swiftlint:disable:next force_cast
                self = .value(CFBooleanGetValue((value as! CFBoolean)))
            } else {
                self = .failed
            }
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
/// A field is secure if its role or subrole is `AXSecureTextField`, or if it
/// reports `AXContainsProtectedContent` as true (a public attribute fields use
/// to mark content that must not leave them, with or without the subrole). It
/// is safe only if every attribute was read successfully and none says secure,
/// with one exception: a missing subrole or a missing protected-content flag is
/// normal (AppKit's plain text field reports `attributeUnsupported` for the
/// subrole, measured on macOS 27) and counts as not secure. A missing role
/// never does: every element has one, so not being able to read it means we
/// can't tell.
nonisolated enum SecureFieldClassifier {
    static let secureValue = kAXSecureTextFieldSubrole as String
    static let protectedContentAttribute = NSAccessibility.Attribute.containsProtectedContent.rawValue

    /// Reads the three attributes in order (role, subrole, protected content)
    /// through `readAttribute` and classifies the element. This is the whole
    /// of what is asked of an element before its text or selection is read.
    static func verdict(readAttribute: (String) -> (error: AXError, value: CFTypeRef?)) -> SecureVerdict {
        func string(_ attribute: String) -> AXStringRead {
            let result = readAttribute(attribute)
            return AXStringRead(error: result.error, value: result.value)
        }
        let role = string(kAXRoleAttribute)
        let subrole = string(kAXSubroleAttribute)
        let protected = readAttribute(protectedContentAttribute)
        return verdict(
            role: role, subrole: subrole, protectedContent: AXBoolRead(error: protected.error, value: protected.value)
        )
    }

    static func verdict(role: AXStringRead, subrole: AXStringRead, protectedContent: AXBoolRead = .absent) -> SecureVerdict {
        if role == .value(secureValue) || subrole == .value(secureValue) || protectedContent == .value(true) {
            return .secure
        }
        guard case .value = role else { return .unknown }
        guard protectedContent != .failed else { return .unknown }
        switch subrole {
        case .value, .absent: return .notSecure
        case .failed: return .unknown
        }
    }
}
