@testable import EchoNode
import Foundation
import Sparkle
import Testing

/// The built app's Info.plist (the test host is the app bundle) carries what
/// Sparkle needs, and the version scheme orders updates correctly. Offline:
/// nothing here starts an updater or touches the network or a defaults domain.
struct UpdaterConfigurationTests {
    private var info: [String: Any] {
        Bundle.main.infoDictionary ?? [:]
    }

    @Test func theFeedIsTheLatestReleasesAppcastOverHTTPS() throws {
        let feed = try #require(info["SUFeedURL"] as? String)
        let url = try #require(URL(string: feed))
        #expect(url.scheme == "https")
        #expect(url.host == "github.com")
        #expect(url.path == "/jmpijll/echonode/releases/latest/download/appcast.xml")
    }

    @Test func updatesAreVerifiedAndNeverInstalledOrProfiledBehindTheUsersBack() {
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SURequireFeedBundleIdentifier"] as? Bool == true, "a feed must name this app")
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SUAllowsPackageUpdates"] as? Bool == false)
        #expect(info["SUEnableSystemProfiling"] as? Bool == false)
        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == false)
    }

    @Test func consentIsLeftToSparkleAndAKeyIsConfigured() {
        #expect(info["SUEnableAutomaticChecks"] == nil, "setting it would skip Sparkle's consent prompt")
        #expect(info["SUScheduledCheckInterval"] == nil)
        let key = info["SUPublicEDKey"] as? String
        #expect(key?.isEmpty == false, "the build setting SPARKLE_PUBLIC_ED_KEY must expand to a value")
        #expect(key?.contains("$(") == false)
    }

    @Test func theBundleVersionIsTheMarketingVersion() throws {
        let marketing = try #require(info["CFBundleShortVersionString"] as? String)
        let bundle = try #require(info["CFBundleVersion"] as? String)
        #expect(bundle == marketing, "Sparkle orders by CFBundleVersion, so it must grow with the release")
        let parts = marketing.split(separator: ".", omittingEmptySubsequences: false)
        #expect(parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }, "\(marketing) is not numeric X.Y.Z")
    }

    @Test func sparkleOrdersOurVersionsNumerically() {
        let comparator = SUStandardVersionComparator()
        func order(_ older: String, _ newer: String) -> ComparisonResult {
            comparator.compareVersion(older, toVersion: newer)
        }
        #expect(order("4.4.1", "4.4.2") == .orderedAscending)
        #expect(order("4.4.1", "4.5.0") == .orderedAscending)
        #expect(order("4.9.0", "4.10.0") == .orderedAscending, "10 is newer than 9, not older as text")
        #expect(order("4.99.9", "5.0.0") == .orderedAscending)
        #expect(order("4.4.1", "4.4.1") == .orderedSame)
        // The old scheme: every build was "1", so no release could ever be newer.
        #expect(order("1", "4.4.1") == .orderedAscending)
        #expect(order("4.4.2", "4.4.1") == .orderedDescending)
    }
}
