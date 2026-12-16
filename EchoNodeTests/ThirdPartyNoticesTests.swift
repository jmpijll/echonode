import Foundation
import Testing

struct ThirdPartyNoticesTests {
    @Test func appBundleIncludesNoticesForEveryProjectPackage() throws {
        let url = try #require(Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"))
        let notices = try String(contentsOf: url, encoding: .utf8)

        let projectURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("project.yml")
        let project = try String(contentsOf: projectURL, encoding: .utf8)
        // XcodeGen package IDs are the two-space keys under the top-level packages section.
        let packages = try #require(project.firstMatch(of: /(?:^|\n)packages:\n((?:[ \t][^\n]*\n|\n)+)/))
        let ids = packages.1.matches(of: /^ {2}([\w.-]+):/.anchorsMatchLineEndings()).map { String($0.1) }
        try #require(!ids.isEmpty)

        let noticeLines = notices.split(separator: "\n")
        for id in ids {
            #expect(noticeLines.contains { $0.hasPrefix("Package: \(id) ") }, "Missing notice for \(id)")
        }
    }
}
