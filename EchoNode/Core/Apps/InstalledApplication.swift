import AppKit
import Foundation

/// One installed macOS application, for the bundle-ID pickers in Settings
/// (M13) — replaces free-text bundle ID fields, which required a user to
/// already know (or go look up) an app's identifier.
nonisolated struct InstalledApplication: Identifiable, Hashable, Sendable {
    let bundleID: String
    let displayName: String
    /// Filesystem path of the `.app` bundle — used to look up its icon
    /// lazily at render time (`NSWorkspace.icon(forFile:)` rather than
    /// storing an `NSImage`, which isn't safely `Sendable`).
    let bundlePath: String

    var id: String {
        bundleID
    }
}

/// Scans standard application directories for installed apps. `@MainActor`
/// since it's only ever used from Settings views; the scan itself is cheap
/// enough (a directory listing plus reading each bundle's `Info.plist`, not
/// touching file contents) to not need a background actor.
@MainActor enum InstalledApplicationDirectory {
    /// Installed apps don't change within a single Settings session, and
    /// re-scanning `/Applications` on every picker keystroke would be
    /// wasteful — cache once per app launch.
    private static var cached: [InstalledApplication]?

    static func all() -> [InstalledApplication] {
        if let cached {
            return cached
        }
        let directories = ([
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first
        ] as [URL?]).compactMap(\.self)

        var seenBundleIDs = Set<String>()
        var apps: [InstalledApplication] = []
        for directory in directories {
            guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            else { continue }
            for url in contents where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier,
                      seenBundleIDs.insert(bundleID).inserted
                else { continue }
                let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                    ?? url.deletingPathExtension().lastPathComponent
                apps.append(InstalledApplication(bundleID: bundleID, displayName: name, bundlePath: url.path))
            }
        }
        let sorted = apps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        cached = sorted
        return sorted
    }

    /// A friendly name for `bundleID`, for surfaces (like History rows)
    /// that only stored the identifier — falls back to the identifier
    /// itself if the app can't be found (e.g. it was since uninstalled).
    static func displayName(forBundleID bundleID: String) -> String {
        all().first(where: { $0.bundleID == bundleID })?.displayName ?? bundleID
    }
}
