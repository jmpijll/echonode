@testable import EchoNode
import Testing

@MainActor
struct TestHostIsolationTests {
    @Test func hostIsDetectedAsHostedByTests() {
        #expect(AppInfo.isHostedByTests)
    }

    /// `AppDependencies.init` is the only place that publishes `shared`, so
    /// `nil` here means the host never ran the app's real startup.
    @Test func hostDidNotRunTheAppsStartup() {
        #expect(AppDependencies.shared == nil)
    }
}
