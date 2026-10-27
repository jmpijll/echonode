import AppKit
import SwiftUI

/// An app's own icon, found by bundle ID. Decorative: the name next to it is
/// what VoiceOver reads. An app that can't be found (uninstalled since it was
/// added) gets a dashed placeholder.
struct AppIconView: View {
    let bundleID: String
    let size: CGFloat

    var body: some View {
        Group {
            if let path = iconPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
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
    }

    private var iconPath: String? {
        InstalledApplicationDirectory.all().first { $0.bundleID == bundleID }?.bundlePath
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
    }
}
