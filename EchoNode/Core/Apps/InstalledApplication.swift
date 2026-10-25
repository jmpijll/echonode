import AppKit
import Foundation
import os

/// One installed macOS application, for the bundle-ID pickers in Settings
/// (M13) — replaces free-text bundle ID fields, which required a user to
/// already know (or go look up) an app's identifier.
nonisolated struct InstalledApplication: Identifiable, Hashable {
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

/// Scans standard application directories for installed apps (a directory
/// listing plus reading each bundle's `Info.plist`, not touching file
/// contents). Callable from any thread, so the Library's background stats can
/// resolve app names without a first lookup stalling the main actor.
nonisolated enum InstalledApplicationDirectory {
    /// Installed apps don't change within a single Settings session, and
    /// re-scanning `/Applications` on every picker keystroke would be
    /// wasteful — cache once per app launch.
    private static let cache = OSAllocatedUnfairLock<[InstalledApplication]?>(initialState: nil)

    static func all() -> [InstalledApplication] {
        if let cached = cache.withLock({ $0 }) {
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
            collectApps(in: directory, descendingOneLevel: true, seen: &seenBundleIDs, into: &apps)
        }
        let sorted = sortedByName(apps)
        cache.withLock { $0 = sorted }
        return sorted
    }

    /// Collects `.app` bundles in `directory` and — one level deep only —
    /// inside its plain subdirectories. Real apps live one folder down often
    /// enough to matter (`/System/Applications/Utilities` holds Terminal and
    /// Disk Utility; vendors like Adobe group their apps in a folder), but a
    /// full recursive walk of `/Applications` would be wasted work — anything
    /// deeper is reachable via the picker's "Browse for App…" fallback.
    private static func collectApps(
        in directory: URL,
        descendingOneLevel: Bool,
        seen: inout Set<String>,
        into apps: inout [InstalledApplication]
    ) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return }
        for url in contents {
            if url.pathExtension == "app" {
                guard let app = makeApplication(at: url), seen.insert(app.bundleID).inserted else { continue }
                apps.append(app)
            } else if descendingOneLevel,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                collectApps(in: url, descendingOneLevel: false, seen: &seen, into: &apps)
            }
        }
    }

    /// A friendly name for `bundleID`, for surfaces (like History rows)
    /// that only stored the identifier — falls back to the identifier
    /// itself if the app can't be found (e.g. it was since uninstalled).
    static func displayName(forBundleID bundleID: String) -> String {
        all().first(where: { $0.bundleID == bundleID })?.displayName ?? bundleID
    }

    /// Reads app metadata directly from an arbitrary `.app` bundle URL —
    /// for the "Browse for App…" picker fallback (M13.1), which lets a
    /// user pick an app living outside the standard scanned directories
    /// (`all()`'s own scan) via a real Finder-style open panel, the same
    /// pattern several other Mac apps use for this exact situation.
    static func makeApplication(at url: URL) -> InstalledApplication? {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApplication(bundleID: bundleID, displayName: name, bundlePath: url.path)
    }

    /// Adds an app found via `makeApplication(at:)` to the cache so it
    /// resolves correctly (icon, name) everywhere `all()`/`displayName(
    /// forBundleID:)` are used afterward, not just for the one picker
    /// invocation that just found it.
    static func register(_ app: InstalledApplication) {
        var apps = all()
        guard !apps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        apps.append(app)
        let sorted = sortedByName(apps)
        cache.withLock { $0 = sorted }
    }

    private static func sortedByName(_ apps: [InstalledApplication]) -> [InstalledApplication] {
        apps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
