import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

/// The rule behind "may this element be read at all", against every kind of
/// attribute read: success, a missing attribute, errors, and values of the
/// wrong type.
struct SecureFieldVerdictTests {
    private let secure = SecureFieldClassifier.secureValue

    // MARK: - Reducing one attribute read

    @Test func aStringIsAValue() {
        #expect(AXStringRead(error: .success, value: "AXTextField" as CFString) == .value("AXTextField"))
        #expect(AXStringRead(error: .success, value: "" as CFString) == .value(""))
    }

    @Test func aMissingAttributeIsAbsentNotAFailure() {
        #expect(AXStringRead(error: .noValue, value: nil) == .absent)
        #expect(AXStringRead(error: .attributeUnsupported, value: nil) == .absent)
    }

    @Test(arguments: [
        AXError.failure, .illegalArgument, .invalidUIElement, .cannotComplete, .notImplemented, .apiDisabled, .actionUnsupported
    ])
    func anyOtherErrorIsAFailure(error: AXError) {
        #expect(AXStringRead(error: error, value: nil) == .failed)
        #expect(AXStringRead(error: error, value: "AXTextField" as CFString) == .failed, "an error never trusts a value")
    }

    @Test func aValueOfTheWrongTypeIsAFailureEvenOnSuccess() {
        #expect(AXStringRead(error: .success, value: NSNumber(value: 5)) == .failed)
        #expect(AXStringRead(error: .success, value: [1, 2] as CFArray) == .failed)
        #expect(AXStringRead(error: .success, value: nil) == .failed)
    }

    // MARK: - The verdict

    @Test func aSecureSubroleOrRoleIsSecure() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .value(secure)) == .secure)
        #expect(SecureFieldClassifier.verdict(role: .value(secure), subrole: .absent) == .secure)
        #expect(SecureFieldClassifier.verdict(role: .value(secure), subrole: .value(secure)) == .secure)
    }

    @Test func secureStaysSecureWhateverTheOtherReadDid() {
        #expect(SecureFieldClassifier.verdict(role: .failed, subrole: .value(secure)) == .secure)
        #expect(SecureFieldClassifier.verdict(role: .absent, subrole: .value(secure)) == .secure)
        #expect(SecureFieldClassifier.verdict(role: .value(secure), subrole: .failed) == .secure)
    }

    @Test func aReadRoleAndSubroleThatAreNotSecureAreSafe() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .value("AXSearchField")) == .notSecure)
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextArea"), subrole: .value("")) == .notSecure)
    }

    @Test func aMissingSubroleIsNormalAndSafe() {
        // AppKit's plain text field has no subrole: attributeUnsupported (measured on macOS 27).
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .absent) == .notSecure)
    }

    @Test func aFailedSubroleReadIsUnknownNotSafe() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .failed) == .unknown)
    }

    @Test func aRoleThatCannotBeReadIsUnknownNotSafe() {
        for subrole in [AXStringRead.value("AXSearchField"), .absent, .failed] {
            #expect(SecureFieldClassifier.verdict(role: .failed, subrole: subrole) == .unknown)
            #expect(SecureFieldClassifier.verdict(role: .absent, subrole: subrole) == .unknown)
        }
    }

    @Test func onlyNotSecureAllowsReading() {
        #expect(SecureVerdict.notSecure.allowsReading)
        #expect(!SecureVerdict.secure.allowsReading)
        #expect(!SecureVerdict.unknown.allowsReading)
    }

    // MARK: - Protected content

    @Test func aBooleanIsAValueAndOnlyABoolean() {
        #expect(AXBoolRead(error: .success, value: kCFBooleanTrue) == .value(true))
        #expect(AXBoolRead(error: .success, value: kCFBooleanFalse) == .value(false))
        #expect(AXBoolRead(error: .success, value: NSNumber(value: 1)) == .failed, "a number is not a CFBoolean")
        #expect(AXBoolRead(error: .success, value: "true" as CFString) == .failed)
        #expect(AXBoolRead(error: .success, value: nil) == .failed)
        #expect(AXBoolRead(error: .noValue, value: nil) == .absent)
        #expect(AXBoolRead(error: .attributeUnsupported, value: nil) == .absent)
        #expect(AXBoolRead(error: .cannotComplete, value: kCFBooleanFalse) == .failed)
    }

    @Test func protectedContentMakesAFieldSecureWithOrWithoutTheSubrole() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .absent, protectedContent: .value(true)) == .secure)
        #expect(SecureFieldClassifier.verdict(
            role: .value("AXTextField"),
            subrole: .value("AXSearchField"),
            protectedContent: .value(true)
        ) == .secure)
        #expect(SecureFieldClassifier.verdict(role: .failed, subrole: .failed, protectedContent: .value(true)) == .secure)
    }

    @Test func aFieldThatSaysItIsNotProtectedOrHasNoSuchFlagIsSafe() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .absent, protectedContent: .value(false)) == .notSecure)
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .absent, protectedContent: .absent) == .notSecure)
    }

    @Test func aProtectedFlagThatCannotBeReadIsUnknownNotSafe() {
        #expect(SecureFieldClassifier.verdict(role: .value("AXTextField"), subrole: .absent, protectedContent: .failed) == .unknown)
        #expect(SecureFieldClassifier
            .verdict(role: .value("AXTextField"), subrole: .value("AXSearchField"), protectedContent: .failed) == .unknown)
    }

    // MARK: - Through synthetic Accessibility answers

    /// Answers `readAttribute` from a table and records which attributes were asked, in order.
    private func verdict(
        role: (AXError, CFTypeRef?) = (.success, "AXTextField" as CFString),
        subrole: (AXError, CFTypeRef?) = (.attributeUnsupported, nil),
        protected: (AXError, CFTypeRef?) = (.attributeUnsupported, nil)
    ) -> (SecureVerdict, [String]) {
        var asked: [String] = []
        let verdict = SecureFieldClassifier.verdict { attribute in
            asked.append(attribute)
            let answer: (AXError, CFTypeRef?) = switch attribute {
            case kAXRoleAttribute: role
            case kAXSubroleAttribute: subrole
            case SecureFieldClassifier.protectedContentAttribute: protected
            default: (.failure, nil)
            }
            return (answer.0, answer.1)
        }
        return (verdict, asked)
    }

    @Test func aPlainTextFieldIsReadable() {
        #expect(verdict().0 == .notSecure)
    }

    @Test func aTextFieldWithNoSubroleThatReportsProtectedContentIsNotReadable() {
        let (result, _) = verdict(protected: (.success, kCFBooleanTrue))
        #expect(result == .secure)
        #expect(!result.allowsReading)
    }

    @Test func aProtectedFlagOfFalseIsReadable() {
        #expect(verdict(protected: (.success, kCFBooleanFalse)).0 == .notSecure)
    }

    @Test(arguments: [AXError.cannotComplete, .invalidUIElement, .illegalArgument, .failure])
    func aFailedProtectedReadIsNotReadable(error: AXError) {
        #expect(verdict(protected: (error, nil)).0 == .unknown)
    }

    @Test func aMalformedProtectedValueIsNotReadable() {
        #expect(verdict(protected: (.success, NSNumber(value: 1))).0 == .unknown)
        #expect(verdict(protected: (.success, "true" as CFString)).0 == .unknown)
    }

    @Test func aSecureSubroleStillWinsOverAnUnreadableFlag() {
        #expect(verdict(subrole: (.success, SecureFieldClassifier.secureValue as CFString), protected: (.failure, nil)).0 == .secure)
    }

    @Test func theVerdictAsksOnlyForRoleSubroleAndTheProtectedFlagInThatOrder() {
        let (_, asked) = verdict()
        #expect(asked == [kAXRoleAttribute, kAXSubroleAttribute, SecureFieldClassifier.protectedContentAttribute])
        #expect(!asked.contains(kAXValueAttribute))
        #expect(!asked.contains(kAXSelectedTextRangeAttribute))
        #expect(!asked.contains(kAXSelectedTextAttribute))
    }

    @Test func theProtectedAttributeIsTheOneApplePublishes() {
        #expect(SecureFieldClassifier.protectedContentAttribute == "AXContainsProtectedContent")
    }
}
