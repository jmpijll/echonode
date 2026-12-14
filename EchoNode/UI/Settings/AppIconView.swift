import AppKit
import SwiftUI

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
