import AVFoundation
@testable import EchoNode
import Testing

struct PermissionStatusTests {
    @Test func microphoneMapping() {
        #expect(PermissionStatus(microphone: .authorized) == .granted)
        #expect(PermissionStatus(microphone: .notDetermined) == .notDetermined)
        #expect(PermissionStatus(microphone: .denied) == .denied)
        #expect(PermissionStatus(microphone: .restricted) == .denied)
    }

    @Test func accessibilityMapping() {
        #expect(PermissionStatus(accessibilityTrusted: true) == .granted)
        // AX has no notDetermined state — untrusted is treated as not granted.
        #expect(PermissionStatus(accessibilityTrusted: false) == .denied)
    }

    @Test func isGrantedIsTrueOnlyForGranted() {
        #expect(PermissionStatus.granted.isGranted)
        #expect(!PermissionStatus.denied.isGranted)
        #expect(!PermissionStatus.notDetermined.isGranted)
    }
}
