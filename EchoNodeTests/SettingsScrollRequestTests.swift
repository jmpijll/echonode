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

    @Test func delayedDestinationAcknowledgesThePendingRequest() {
        let request = SettingsScrollRequest()
        let target = SettingsAnchor(tab: .library, label: "Pace")
        request.request(target)
        let count = request.count
        // Nothing expires on a timer: only `expire(_:)` or `consume()` clears
        // a pending request, so a destination that appears later can still
        // acknowledge it. No wall-clock wait is part of that contract.
        #expect(request.isPending)
        #expect(request.readyCount != count)
        request.acknowledge(SettingsAnchor(tab: .library, label: "Coach"))
        #expect(request.readyCount != count)
        request.acknowledge(target)
        #expect(request.readyCount == count)
        request.consume()
        #expect(!request.isPending)
    }

    @Test func oldTimeoutCannotExpireANewerRequest() {
        let request = SettingsScrollRequest()
        request.request()
        let oldCount = request.count
        request.request(SettingsAnchor(tab: .library, label: "Pace"))
        request.expire(oldCount)
        #expect(request.isPending)
        request.expire(request.count)
        #expect(!request.isPending)
    }
}
