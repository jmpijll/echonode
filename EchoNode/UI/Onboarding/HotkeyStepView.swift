import KeyboardShortcuts
import SwiftUI

/// Picks the primary dictation shortcut and whether it is hold-to-talk or a
/// toggle. Fn is the default; a recorded shortcut covers Macs without a
/// usable Fn key. It writes the same settings the Dictation pane does.
struct HotkeyStepView: View {
    let settings: SettingsStore
    let accessibilityGranted: Bool
    /// The recorded custom shortcut as displayed ("⌥Space"), `nil` when none —
    /// owned by `OnboardingView` so its Continue button can require one.
    @Binding var customShortcut: String?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Choose Your Dictation Shortcut")
                .font(.title2.bold())

            VStack(spacing: 8) {
                ShortcutChoiceRow(
                    title: "Fn (Globe) key",
                    detail: "The default. Works in every app.",
                    isSelected: settings.fnKeyEnabled
                ) { settings.fnKeyEnabled = true }
                ShortcutChoiceRow(
                    title: "A different shortcut",
                    detail: "Use this if your Mac has no Fn key, or you'd rather use another one.",
                    isSelected: !settings.fnKeyEnabled
                ) { settings.fnKeyEnabled = false }
            }
            .frame(maxWidth: 420)

            if settings.fnKeyEnabled {
                fnDetails
            } else {
                // The recorder's unbound placeholder truncates in Dutch (a
                // fixed internal width of the package's control), the same
                // known limitation as in Settings.
                KeyboardShortcuts.Recorder("Custom shortcut", name: .dictation) { shortcut in
                    customShortcut = shortcut?.description
                }
                if customShortcut == nil {
                    Label("Record a shortcut to continue.", systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Picker("Hotkey behavior", selection: modeBinding) {
                ForEach(offeredModes, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            Text(modeBinding.wrappedValue.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Text("You can add more shortcuts later in Settings → Dictation.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var fnDetails: some View {
        Text(
            """
            Tip: set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” \
            so macOS dictation does not open alongside EchoNode.
            """
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        if !accessibilityGranted {
            Label(
                "The Fn key needs Accessibility access — go back to the Accessibility step to grant it.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout)
            .foregroundStyle(.orange)
        }
    }

    /// Hold-to-talk and toggle; hybrid only when it is already the stored
    /// choice, so nobody loses a setting they picked in Settings.
    private var offeredModes: [HotkeyMode] {
        modeBinding.wrappedValue == .hybrid ? HotkeyMode.allCases : [.pushToTalk, .toggle]
    }

    private var modeBinding: Binding<HotkeyMode> {
        Binding(
            get: { settings.fnKeyEnabled ? settings.fnKeyMode : settings.keyboardShortcutMode },
            set: { mode in
                if settings.fnKeyEnabled {
                    settings.fnKeyMode = mode
                } else {
                    settings.keyboardShortcutMode = mode
                }
            }
        )
    }
}

private struct ShortcutChoiceRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fontWeight(.semibold)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
