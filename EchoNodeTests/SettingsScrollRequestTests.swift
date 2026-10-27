@testable import EchoNode
import Testing

@MainActor
struct SettingsScrollRequestTests {
    @Test func aRequestIsPendingUntilConsumed() {
        let request = SettingsScrollRequest()
        #expect(!request.isPending)

        request.request()
        #expect(request.isPending)

        request.consume()
        #expect(!request.isPending)
    }

    @Test func everyRequestChangesTheCountEvenWhenOneIsAlreadyPending() {
        let request = SettingsScrollRequest()
        request.request()
        let first = request.count
        request.request()
        #expect(request.count != first)

        request.consume()
        request.request()
        #expect(request.count > first + 1)
    }

    @Test func requestCarriesTheTargetAndSelectedApp() {
        let request = SettingsScrollRequest()
        let target = SettingsAnchor(tab: .apps, label: "App detail")
        request.request(target, appBundleID: "example.app")
        #expect(request.target == target)
        #expect(request.appBundleID == "example.app")
        request.request()
        #expect(request.target == SettingsAnchor(tab: .general, label: "Microphone"))
        #expect(request.appBundleID == nil)
    }
}
