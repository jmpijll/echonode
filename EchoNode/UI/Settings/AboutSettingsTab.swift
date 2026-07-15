import AppKit
import SwiftUI

struct AboutSettingsTab: View {
    var body: some View {
        VStack(spacing: 12) {
            // The real built app icon (M13) — was a generic SF Symbol,
            // unrelated to the actual icon built in M9.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            Text(AppInfo.name)
                .font(.title2.bold())
            Text("Version \(AppInfo.version)")
                .foregroundStyle(.secondary)

            Text(AppInfo.privacyStatement)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)

            HStack(spacing: 16) {
                Link("GitHub", destination: AppInfo.repositoryURL)
                Link("Report an Issue", destination: AppInfo.issuesURL)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .padding(.vertical, 24)
    }
}
