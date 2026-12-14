import AppKit

/// Loads app icons off the main actor and keeps a bounded LRU cache by bundle ID,
/// so a list of apps draws immediately and a revisited row never hits the disk
/// again. Concurrent requests for the same bundle ID share one in-flight load,
/// and a pruned entry can never be repopulated by a completion that was already
/// in flight. Icons are kept as thumbnails for the largest size the pane draws,
/// not the multi-resolution originals. An app that can't be found is not
/// remembered: it may be installed later.
@MainActor final class AppIconCache {
    static let shared = AppIconCache()
    static let defaultMaxEntries = 128

    private struct InFlightRequest {
        let id: UInt64
        let task: Task<NSImage?, Never>
    }

    private var images: [String: NSImage] = [:]
    private var accessOrder: [String] = []
    private var inFlight: [String: InFlightRequest] = [:]
    private var nextRequestID: UInt64 = 0
    private let maxEntries: Int
    private let onJoinInFlight: (@MainActor () -> Void)?
    private let loader: @Sendable (String) async -> NSImage?

    init(
        maxEntries: Int = AppIconCache.defaultMaxEntries,
        loader: @escaping @Sendable (String) async -> NSImage? = { bundleID in
            await AppIconCache.workspaceIcon(forBundleID: bundleID)
        },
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
        let loader = loader
        let task = Task<NSImage?, Never> { [weak self] in
            let image = await loader(bundleID)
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
        inFlight[bundleID] = InFlightRequest(id: requestID, task: task)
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

    /// The icon for `bundleID`, resolved from the scanned application
    /// directories — the warm snapshot first, then the single-flight async
    /// scan, then Launch Services. Deliberately async: a cold lookup awaits
    /// `InstalledApplicationDirectory.loadAll()` instead of blocking a
    /// cooperative-pool thread on the synchronous snapshot's semaphore.
    nonisolated static func workspaceIcon(
        forBundleID bundleID: String,
        in directory: InstalledApplicationDirectory = .shared
    ) async -> NSImage? {
        var bundlePath = directory.cachedAll().first { $0.bundleID == bundleID }?.bundlePath
        if bundlePath == nil {
            bundlePath = await directory.loadAll().first { $0.bundleID == bundleID }?.bundlePath
        }
        if bundlePath == nil {
            bundlePath = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        }
        return bundlePath.map { thumbnail(of: NSWorkspace.shared.icon(forFile: $0)) }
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
