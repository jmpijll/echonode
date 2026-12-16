import Foundation
import Testing

struct ThirdPartyNoticesTests {
    @Test func appBundleContainsTheCheckedInNoticeText() throws {
        let bundledURL = try #require(Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"))
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("EchoNode/Resources/ThirdPartyNotices.txt")
        #expect(try Data(contentsOf: bundledURL) == Data(contentsOf: sourceURL))
    }
}
