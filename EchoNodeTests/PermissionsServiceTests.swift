@testable import EchoNode
import Testing

@MainActor
struct PermissionsServiceTests {
    @Test func readsTheInjectedStatusAtInit() {
        let service = PermissionsService(readStatus: { (.granted, .denied) })

        #expect(service.microphone == .granted)
        #expect(service.accessibility == .denied)
        #expect(!service.allGranted)
    }

    @Test func refreshPicksUpAChangedStatus() {
        var current: (microphone: PermissionStatus, accessibility: PermissionStatus) = (.notDetermined, .denied)
        let service = PermissionsService(readStatus: { current })
        #expect(!service.allGranted)

        current = (.granted, .granted)
        service.refresh()

        #expect(service.allGranted)
    }
}
