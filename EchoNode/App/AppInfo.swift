import Foundation
import Security

/// Static information about the app, for About surfaces.
enum AppInfo {
    static let name = "EchoNode"

    /// Whether this process is the host app of an XCTest bundle. `EchoNodeTests`
    /// is hosted by the real app (same bundle ID as the owner's copy), so
    /// without this gate every test run would execute the full startup against
    /// the owner's real defaults, store and recovery spool. The entry point in
    /// `EchoNodeApp.swift` is the one place that acts on it.
    static var isHostedByTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Marketing version from the bundle (MARKETING_VERSION in project.yml).
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static let repositoryURL = URL(string: "https://github.com/jmpijll/echonode")!
    static let issuesURL = URL(string: "https://github.com/jmpijll/echonode/issues")!
    /// "Check for Updates…" (M14/ADR 0007) opens this rather than checking
    /// in-app — the repo must stay private (`AGENTS.md`), so an anonymous
    /// in-app version check would always silently fail; the owner's own
    /// authenticated browser session already has access.
    static let releasesURL = URL(string: "https://github.com/jmpijll/echonode/releases")!

    /// Whether the menu offers "Check for Updates…". Off until the public
    /// launch brings a real updater; the item and its action stay in place
    /// so that change is one flag.
    static let offersUpdateCheck = false

    static let privacyStatement = String(
        localized: "EchoNode runs entirely on this Mac. Audio, transcripts, and settings never leave your device."
    )

    /// Whether the running binary is ad-hoc signed (no Developer ID team) —
    /// checked live so onboarding's TCC-reset caveat only shows for local
    /// source builds, not the notarized release (which keeps its
    /// permissions across updates, same team every time).
    static var isAdHocSigned: Bool {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return true }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else { return true }
        var info: CFDictionary?
        guard
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let signingInfo = info as? [String: Any]
        else { return true }
        let teamID = signingInfo[kSecCodeInfoTeamIdentifier as String] as? String
        return teamID?.isEmpty ?? true
    }
}
