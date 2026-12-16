import SwiftUI

struct LanguagesStepView: View {
    let settings: SettingsStore
    @State private var showAll = false

    init(settings: SettingsStore, initiallyExpanded: Bool = false) {
        self.settings = settings
        _showAll = State(initialValue: initiallyExpanded)
    }

    private var systemCode: String? {
        Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier).language.languageCode?.identifier
    }

    private var commonCodes: [String] {
        OnboardingLanguages.common(systemCode: systemCode)
    }

    private var allCodes: [String] {
        OnboardingLanguages.all(systemCode: systemCode, available: DictationLanguage.selectable.compactMap(\.isoCode))
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "character.bubble")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Which languages do you speak?")
                .font(.title2.bold())
            Text("EchoNode only suggests switching to languages you select here.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
                    ForEach(showAll ? allCodes : commonCodes, id: \.self) { code in
                        let selected = settings.spokenLanguageCodes?.contains(code) == true
                        Button {
                            var codes = settings.spokenLanguageCodes ?? []
                            if selected {
                                codes.removeAll { $0 == code }
                            } else {
                                codes.append(code)
                            }
                            settings.spokenLanguageCodes = codes
                        } label: {
                            HStack(spacing: 4) {
                                if selected {
                                    Image(systemName: "checkmark")
                                }
                                Text(DictationLanguage(isoCode: code).displayName)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(
                                selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .frame(maxWidth: 440, maxHeight: showAll ? .infinity : 100)
            Button {
                showAll.toggle()
            } label: {
                if showAll {
                    Text("Show fewer languages")
                } else {
                    let count = "\(allCodes.count)"
                    Text("Show all \(count) languages ›")
                }
            }
            .buttonStyle(.link)
            Spacer(minLength: 0)
        }
        .onAppear {
            guard settings.spokenLanguageCodes == nil else { return }
            settings.spokenLanguageCodes = OnboardingLanguages.preselected(systemCode: systemCode)
        }
    }
}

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
                Hold a key and speak to put cleaned-up text in the app you're using. \
                Speech recognition and AI cleanup run on this Mac. EchoNode doesn't upload your audio or transcripts.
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
                EchoNode processes recordings on this Mac and never uploads them. When you stop or cancel, it tries to delete the backup. \
                If cleanup is interrupted or fails, EchoNode can recover the recording or remove the backup at the next launch. \
                To keep playable copies of dictations, go to Settings → Library.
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
