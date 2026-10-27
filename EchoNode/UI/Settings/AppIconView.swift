import AppKit
import SwiftUI

/// Loads app icons off the main actor and keeps them by bundle ID, so a list
/// of apps draws immediately and a revisited row never hits the disk again.
/// An app that can't be found is not remembered: it may be installed later.
@MainActor final class AppIconCache {
    static let shared = AppIconCache()

    private let images = NSCache<NSString, NSImage>()
    private let loader: @Sendable (String) -> NSImage?

    init(loader: @escaping @Sendable (String) -> NSImage? = AppIconCache.workspaceIcon(forBundleID:)) {
        self.loader = loader
    }

    func cached(_ bundleID: String) -> NSImage? {
        images.object(forKey: bundleID as NSString)
    }

    func icon(for bundleID: String) async -> NSImage? {
        if let image = cached(bundleID) {
            return image
        }
        let loader = loader
        let image = await Task.detached { loader(bundleID) }.value
        if let image {
            images.setObject(image, forKey: bundleID as NSString)
        }
        return image
    }

    nonisolated static func workspaceIcon(forBundleID bundleID: String) -> NSImage? {
        let path = InstalledApplicationDirectory.all().first { $0.bundleID == bundleID }?.bundlePath
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        return path.map { NSWorkspace.shared.icon(forFile: $0) }
    }
}

/// An app's own icon, found by bundle ID. Decorative: the name next to it is
/// what VoiceOver reads. Until the icon has loaded, and for an app that can't
/// be found (uninstalled since it was added), it shows a dashed placeholder.
struct AppIconView: View {
    let bundleID: String
    let size: CGFloat

    @State private var loaded: NSImage?

    var body: some View {
        Group {
            if let image = AppIconCache.shared.cached(bundleID) ?? loaded {
                Image(nsImage: image)
                    .resizable()
            } else {
                Image(systemName: "app.dashed")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: bundleID) {
            loaded = await AppIconCache.shared.icon(for: bundleID)
        }
    }
}
