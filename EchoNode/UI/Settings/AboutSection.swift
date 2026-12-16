import AppKit
import SwiftUI

/// App identity at the bottom of Settings → General: icon, version, the
/// privacy statement and the project links.
struct AboutSection: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var showsAcknowledgements = false

    private static let notices = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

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
            Toggle("Automatically check for updates", isOn: Binding(
                get: { dependencies.updates.automaticallyChecksForUpdates },
                set: { dependencies.updates.setAutomaticallyChecks($0) }
            ))
            .disabled(!dependencies.updates.isRunning)
            .settingsAnchor(.general, "Automatically check for updates")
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
            if let notices = Self.notices {
                Button("Acknowledgements") {
                    showsAcknowledgements = true
                }
                .settingsAnchor(.general, "Acknowledgements")
                .sheet(isPresented: $showsAcknowledgements) {
                    acknowledgementSheet(notices)
                }
            }
            HStack(spacing: 16) {
                Link("GitHub", destination: AppInfo.repositoryURL)
                    .settingsAnchor(.general, "GitHub")
                Link("Report an Issue", destination: AppInfo.issuesURL)
                    .settingsAnchor(.general, "Report an Issue")
            }
        }
        .settingsAnchor(.general, "About")
    }

    private func acknowledgementSheet(_ notices: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Acknowledgements")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                Text(verbatim: notices)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            Button("Done") {
                showsAcknowledgements = false
            }
            .keyboardShortcut(.cancelAction)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .frame(width: 620, height: 480)
    }
}
