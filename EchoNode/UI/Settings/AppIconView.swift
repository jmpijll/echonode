import AppKit
import SwiftUI

/// Loads app icons off the main actor and keeps a bounded LRU cache by bundle ID,
/// so a list of apps draws immediately and a revisited row never hits the disk
/// again. Concurrent requests for the same bundle ID share one in-flight load,
/// and pruning bumps a generation so a stale completion can never repopulate an
/// entry that was pruned mid-flight. Icons are kept as thumbnails for the largest
/// size the pane draws, not the multi-resolution originals. An app that can't be
/// found is not remembered: it may be installed later.
@MainActor final class AppIconCache {
    static let shared = AppIconCache()
    static let defaultMaxEntries = 128

    private struct InFlightRequest {
        let id: UInt64
        let generation: UInt64
        let task: Task<NSImage?, Never>
    }

    private var images: [String: NSImage] = [:]
    private var accessOrder: [String] = []
    private var inFlight: [String: InFlightRequest] = [:]
    private var nextRequestID: UInt64 = 0
    private var pruneGeneration: UInt64 = 0
    private let maxEntries: Int
    private let onJoinInFlight: (@MainActor () -> Void)?
    private let loader: @Sendable (String) -> NSImage?

    init(
        maxEntries: Int = AppIconCache.defaultMaxEntries,
        loader: @escaping @Sendable (String) -> NSImage? = AppIconCache.workspaceIcon(forBundleID:),
        onJoinInFlight: (@MainActor () -> Void)? = nil
    ) {
        self.maxEntries = max(0, maxEntries)
        self.loader = loader
        self.onJoinInFlight = onJoinInFlight
    }

    var count: Int {
        images.count
    }

    func cached(_ bundleID: String) -> NSImage? {
        guard let image = images[bundleID] else { return nil }
        touch(bundleID)
        return image
    }

    /// Forgets the icons of apps that are no longer listed and invalidates
    /// any in-flight loads for pruned bundle IDs so they cannot repopulate
    /// the cache when they finish.
    func prune(keeping bundleIDs: Set<String>) {
        pruneGeneration &+= 1
        images = images.filter { bundleIDs.contains($0.key) }
        accessOrder.removeAll { !bundleIDs.contains($0) }
        inFlight = inFlight.filter { bundleIDs.contains($0.key) }
    }

    func icon(for bundleID: String) async -> NSImage? {
        if let image = cached(bundleID) {
            return image
        }
        if let existing = inFlight[bundleID] {
            onJoinInFlight?()
            return await existing.task.value
        }

        nextRequestID &+= 1
        let requestID = nextRequestID
        let startedGeneration = pruneGeneration
        let loader = loader
        let task = Task<NSImage?, Never> { [weak self] in
            let image = await Task.detached(priority: .utility) {
                loader(bundleID)
            }.value
            guard let self,
                  let current = inFlight[bundleID],
                  current.id == requestID
            else {
                return nil
            }
            inFlight.removeValue(forKey: bundleID)
            if let image {
                store(image, for: bundleID)
            }
            return image
        }
        inFlight[bundleID] = InFlightRequest(id: requestID, generation: startedGeneration, task: task)
        return await task.value
    }

    private func store(_ image: NSImage, for bundleID: String) {
        guard maxEntries > 0 else { return }
        images[bundleID] = image
        touch(bundleID)
        while images.count > maxEntries, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            images.removeValue(forKey: oldest)
        }
    }

    private func touch(_ bundleID: String) {
        accessOrder.removeAll { $0 == bundleID }
        accessOrder.append(bundleID)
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
    var cache: AppIconCache = .shared

    @State private var loaded: (bundleID: String, image: NSImage)?

    private var displayedImage: NSImage? {
        if let cached = cache.cached(bundleID) {
            return cached
        }
        return loaded?.bundleID == bundleID ? loaded?.image : nil
    }

    var body: some View {
        Group {
            if let image = displayedImage {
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
        .onChange(of: bundleID) { _, newBundleID in
            if loaded?.bundleID != newBundleID {
                loaded = nil
            }
        }
        .task(id: bundleID) {
            let targetBundleID = bundleID
            loaded = nil
            if let cached = cache.cached(targetBundleID) {
                loaded = (targetBundleID, cached)
                return
            }
            let image = await cache.icon(for: targetBundleID)
            guard !Task.isCancelled, targetBundleID == bundleID else { return }
            loaded = image.map { (targetBundleID, $0) }
        }
    }
}
