import SwiftUI

struct WelcomeStepView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(.tint)
            Text("Welcome to EchoNode")
                .font(.title.bold())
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
            Text("Two permissions are needed to make that work. The next steps walk you through them.")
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
        VStack(spacing: 14) {
            Image(systemName: "mic.fill")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.tint)
            Text("Microphone Access")
                .font(.title2.bold())
            Text(
                """
                EchoNode listens only while you dictate. Audio is transcribed on this Mac and never uploaded; \
                it sits in a temporary recovery file while you record and is deleted as soon as the dictation ends.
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
        VStack(spacing: 14) {
            Image(systemName: "accessibility")
                .font(.system(size: 40, weight: .medium))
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

/// M32 — lets a first-time user compare and pick a transcription engine
/// before finishing setup. Purely a convenience: it just sets
/// `settings.transcriptionEngine`, the same property Settings → Transcription
/// exposes, so nothing here is a one-time or irreversible choice.
struct EngineStepView: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        VStack(spacing: 10) {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.tint)
            Text("Choose a Transcription Engine")
                .font(.title2.bold())
            Text(
                """
                EchoNode ships several on-device engines with different tradeoffs. Pick a default — you can \
                change this anytime in Settings, or per app.
                """
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 420)

            // A `ScrollView`, not a plain `VStack`, so all four rows' full
            // text stays readable (not truncated) regardless of how much
            // vertical room the fixed-size onboarding window leaves this
            // step — the header text above already varies in length per
            // step, so this row list is the one part of the window most
            // likely to need more room than it's given.
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Experimental engines (M47: Nemotron) aren't offered in
                    // onboarding — a first-time user picks from the default
                    // set; they can reveal experimental ones later in Settings.
                    // Same grouping/ordering as Settings → Transcription and
                    // the menu bar (`groupedSelectableEngines`) — streaming is
                    // a picker-organization preference, not a requirement.
                    ForEach(settings.groupedSelectableEngines, id: \.isLive) { group in
                        Text(group.isLive ? "Live text" : "Best quality")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(group.engines, id: \.self) { kind in
                            EngineChoiceRow(kind: kind, isSelected: settings.transcriptionEngine == kind) {
                                settings.transcriptionEngine = kind
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 440)
        }
    }
}

private struct EngineChoiceRow: View {
    let kind: TranscriptionEngineKind
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The badge row has its own per-badge buttons (for hover
            // tooltips) — kept as a sibling here, not nested inside the
            // selection button below, since SwiftUI buttons don't nest well.
            Button(action: select) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.displayName)
                            .fontWeight(.semibold)
                        Text(kind.summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            EngineFeatureBadgeRow(kind: kind)
                .padding(.leading, 26)
        }
        .padding(10)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct DoneStepView: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: dependencies.permissions.allGranted ? "checkmark.circle.fill" : "checkmark.circle.badge.questionmark")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(dependencies.permissions.allGranted ? Color.green : Color.orange)
            Text("You're Set")
                .font(.title2.bold())

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Microphone")
                    PermissionStatusBadge(status: dependencies.permissions.microphone)
                }
                GridRow {
                    Text("Accessibility")
                    PermissionStatusBadge(status: dependencies.permissions.accessibility)
                }
            }
            .padding(.vertical, 4)

            if !dependencies.permissions.allGranted {
                Text("You can grant missing permissions later — reopen this window any time from the menu bar via “Setup & Permissions…”.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 420)
            }

            if AppInfo.isAdHocSigned {
                Text(
                    """
                    Building from source resets these permissions on every rebuild. If dictation \
                    stops working after you rebuild, just run “Setup & Permissions…” again.
                    """
                )
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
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
