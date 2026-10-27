import AppKit
import SwiftUI

/// App identity at the bottom of Settings → General: icon, version, the
/// privacy statement and the project links.
struct AboutSection: View {
    var body: some View {
        Section("About") {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppInfo.name)
                        .font(.headline)
                    Text("Version \(AppInfo.version)")
                        .foregroundStyle(.secondary)
                }
            }
            Text(AppInfo.privacyStatement)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(
                """
                Speech models by NVIDIA (Parakeet, Nemotron), moondream (Parakeet Ultra), OpenAI (Whisper), Silero and \
                pyannote, converted for Apple silicon by FluidInference and Argmax. Released under CC-BY-4.0, MIT and \
                OpenMDW-1.1.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Link("GitHub", destination: AppInfo.repositoryURL)
                    .settingsAnchor(.general, "GitHub")
                Link("Report an Issue", destination: AppInfo.issuesURL)
                    .settingsAnchor(.general, "Report an Issue")
            }
        }
        .settingsAnchor(.general, "About")
    }
}
