import AppKit
import SwiftUI

/// Loads app icons off the main actor and keeps them by bundle ID, so a list
/// of apps draws immediately and a revisited row never hits the disk again.
/// Icons are kept as thumbnails for the largest size the pane draws, not the
/// multi-resolution originals. An app that can't be found is not remembered:
/// it may be installed later.
@MainActor final class AppIconCache {
    static let shared = AppIconCache()

    private var images: [String: NSImage] = [:]
    private let loader: @Sendable (String) -> NSImage?

    init(loader: @escaping @Sendable (String) -> NSImage? = AppIconCache.workspaceIcon(forBundleID:)) {
        self.loader = loader
    }

    func cached(_ bundleID: String) -> NSImage? {
        images[bundleID]
    }

    /// Forgets the icons of apps that are no longer listed.
    func prune(keeping bundleIDs: Set<String>) {
        images = images.filter { bundleIDs.contains($0.key) }
    }

    func icon(for bundleID: String) async -> NSImage? {
        if let image = cached(bundleID) {
            return image
        }
        let loader = loader
        let image = await Task.detached { loader(bundleID) }.value
        if let image {
            images[bundleID] = image
        }
        return image
    }

    /// The largest an icon is drawn, in points; thumbnails hold twice that in pixels.
    nonisolated static let maxPointSize: CGFloat = 40

    nonisolated static func workspaceIcon(forBundleID bundleID: String) -> NSImage? {
        let path = InstalledApplicationDirectory.all().first { $0.bundleID == bundleID }?.bundlePath
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        return path.map { thumbnail(of: NSWorkspace.shared.icon(forFile: $0)) }
    }

    /// A single @2x bitmap of `image`, so nothing keeps the original's larger
    /// representations alive.
    nonisolated static func thumbnail(of image: NSImage) -> NSImage {
        let pixels = Int(maxPointSize * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy, fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        let thumbnail = NSImage(size: NSSize(width: maxPointSize, height: maxPointSize))
        rep.size = thumbnail.size
        thumbnail.addRepresentation(rep)
        return thumbnail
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
