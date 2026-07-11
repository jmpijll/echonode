import Foundation

/// Static information about the app, for About surfaces.
enum AppInfo {
    static let name = "EchoNode"

    /// Marketing version from the bundle (MARKETING_VERSION in project.yml).
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static let repositoryURL = URL(string: "https://github.com/jmpijll/echonode")!
    static let issuesURL = URL(string: "https://github.com/jmpijll/echonode/issues")!

    static let privacyStatement =
        "EchoNode runs entirely on this Mac. Audio, transcripts, and settings never leave your device."
}
