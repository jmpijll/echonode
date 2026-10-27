import SwiftUI

struct WelcomeStepView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Welcome to EchoNode")
                .font(.title2.bold())
            Text(
                """
                Hold a key, speak, and clean text appears in whatever app you're using. \
                Everything — audio, transcription, and AI cleanup — happens on this Mac. \
                Nothing is ever sent anywhere.
                """
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 400)
            Text("Setup takes about a minute: a few permissions, your Speech Engine, your shortcut, and then a first try.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
        }
    }
}

struct MicrophoneStepView: View {
    @Environment(AppDependencies.self) private var dependencies

    private var status: PermissionStatus {
        dependencies.permissions.microphone
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "mic.fill")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Microphone Access")
                .font(.title2.bold())
            Text(
                """
                EchoNode listens only while you dictate. Audio is transcribed on this Mac and never uploaded. \
                By default it sits in a temporary recovery file while you record and is deleted as soon as the dictation ends; \
                you can choose to keep recordings for 7 days in Settings → Library.
                """
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 400)

            PermissionStatusBadge(status: status)

            switch status {
            case .notDetermined:
                Button("Allow Microphone Access") {
                    Task { await dependencies.permissions.requestMicrophoneAccess() }
                }
                .buttonStyle(.borderedProminent)
            case .denied:
                Button("Open System Settings") {
                    dependencies.permissions.openMicrophoneSettings()
                }
                .buttonStyle(.borderedProminent)
                Text(
                    """
                    Enable EchoNode under Privacy & Security → Microphone, then come back — \
                    the status above updates automatically.
                    """
                )
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
            case .granted:
                EmptyView()
            }
        }
    }
}

struct AccessibilityStepView: View {
    @Environment(AppDependencies.self) private var dependencies

    private var status: PermissionStatus {
        dependencies.permissions.accessibility
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "accessibility")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Accessibility Access")
                .font(.title2.bold())
            Text(
                """
                Accessibility access lets EchoNode type the transcribed text into the app \
                you're using and detect the dictation key anywhere.
                """
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 400)

            PermissionStatusBadge(status: status)

            if !status.isGranted {
                HStack(spacing: 10) {
                    Button("Request Access") {
                        dependencies.permissions.requestAccessibilityAccess()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Open System Settings") {
                        dependencies.permissions.openAccessibilitySettings()
                    }
                }
                Text(
                    """
                    Turn on EchoNode under Privacy & Security → Accessibility. macOS only shows \
                    the prompt once — use the settings button if nothing appears.
                    """
                )
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
            }
        }
    }
}

/// Colored live status pill shared by the permission steps.
struct PermissionStatusBadge: View {
    let status: PermissionStatus

    private var color: Color {
        switch status {
        case .granted: .green
        case .denied: .red
        case .notDetermined: .secondary
        }
    }

    private var text: String {
        switch status {
        case .granted: String(localized: "Granted")
        case .denied: String(localized: "Not granted")
        case .notDetermined: String(localized: "Not requested yet")
        }
    }

    var body: some View {
        Label(text, systemImage: status.isGranted ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }
}
