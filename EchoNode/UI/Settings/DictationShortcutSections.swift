import KeyboardShortcuts
import SwiftUI

/// The dictation shortcut: one primary source up front, the other two behind
/// "Add another shortcut…". Every source keeps its own enabled state and
/// hold/toggle/hybrid mode; the primary choice only decides what is shown first.
struct DictationShortcutSections: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var showsOtherShortcuts = false

    var body: some View {
        @Bindable var settings = dependencies.settings
        let primary = settings.primaryHotkeySource
        let others = HotkeySource.allCases.filter { $0 != primary }

        Section {
            Picker("Dictation shortcut", selection: $settings.primaryHotkeySource) {
                ForEach(HotkeySource.allCases, id: \.self) { source in
                    Text(source.displayName).tag(source)
                }
            }
            .settingsAnchor(.dictation, "Dictation shortcut")
            sourceControls(primary)
                .settingsAnchor(.dictation, "Hotkey behavior")
        }

        Section {
            DisclosureGroup("Add another shortcut…", isExpanded: $showsOtherShortcuts) {
                ForEach(others, id: \.self) { source in
                    sourceControls(source)
                }
            }
            .settingsAnchor(.dictation, "Add another shortcut…")
        }
        .onAppear {
            dependencies.shortcutConflicts.refresh()
            showsOtherShortcuts = others.contains(where: isInUse)
            revealSearchTarget()
        }
        .onChange(of: dependencies.microphoneSectionRequest.count) { revealSearchTarget() }
    }

    private func revealSearchTarget() {
        let request = dependencies.microphoneSectionRequest
        guard request.isPending, request.target.tab == .dictation else { return }
        if ["Use the Fn (Globe) key", "Use a spare mouse button", "Button", "Custom shortcut"].contains(request.target.label) {
            showsOtherShortcuts = true
        }
    }

    private func isInUse(_ source: HotkeySource) -> Bool {
        switch source {
        case .fnKey: dependencies.settings.fnKeyEnabled
        case .mouseButton: dependencies.settings.mouseButtonEnabled
        case .keyboardShortcut: dependencies.shortcutConflicts.assignments[.dictation] != nil
        }
    }

    @ViewBuilder
    private func sourceControls(_ source: HotkeySource) -> some View {
        @Bindable var settings = dependencies.settings
        switch source {
        case .fnKey:
            Toggle("Use the Fn (Globe) key", isOn: $settings.fnKeyEnabled)
                .settingsAnchor(.dictation, "Use the Fn (Globe) key")
            if settings.fnKeyEnabled {
                HotkeyModePicker(mode: $settings.fnKeyMode)
                if !dependencies.hotkeys.isFnMonitorActive {
                    AccessibilityWarning(text: "The Fn key needs Accessibility access. Grant it via Setup & Permissions in the menu bar.")
                }
                Text(
                    """
                    Tip: set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” \
                    so macOS dictation does not open alongside EchoNode.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        case .keyboardShortcut:
            RecordedShortcutRow(title: "Custom shortcut", name: .dictation, purpose: .dictation)
                .settingsAnchor(.dictation, "Custom shortcut")
            HotkeyModePicker(mode: $settings.keyboardShortcutMode)
            Text("Works even without Accessibility access.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .mouseButton:
            Toggle("Use a spare mouse button", isOn: $settings.mouseButtonEnabled)
                .settingsAnchor(.dictation, "Use a spare mouse button")
                .settingsAnchor(.dictation, settings.mouseButtonEnabled ? "Use a spare mouse button fallback" : "Button")
            if settings.mouseButtonEnabled {
                Picker("Button", selection: $settings.mouseButtonNumber) {
                    ForEach(Array(3 ... 8), id: \.self) { number in
                        Text("Button \(String(number))").tag(number)
                    }
                }
                .settingsAnchor(.dictation, "Button")
                HotkeyModePicker(mode: $settings.mouseButtonMode)
                if !dependencies.hotkeys.isMouseButtonMonitorActive {
                    AccessibilityWarning(
                        text: "This also needs Accessibility access. Grant it via Setup & Permissions in the menu bar."
                    )
                }
            }
            Text("Left, right, and middle click stay reserved for their normal use; only extra side/back buttons are offered here.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// A recorded shortcut with a live warning when another EchoNode shortcut
/// already uses the same combination.
struct RecordedShortcutRow: View {
    @Environment(AppDependencies.self) private var dependencies
    let title: LocalizedStringKey
    let name: KeyboardShortcuts.Name
    let purpose: ShortcutPurpose
    var note: Text?

    var body: some View {
        // The recorder's own unbound-state placeholder truncates in Dutch:
        // `RecorderCocoa.minimumWidth` is a private 130pt that a wider SwiftUI
        // `.frame()` does not grow. A KeyboardShortcuts limitation, not
        // fixable here short of forking it.
        HStack {
            KeyboardShortcuts.Recorder(title, name: name) { _ in
                dependencies.shortcutConflicts.refresh()
            }
            if let note {
                InfoPopoverButton(text: note)
            }
        }
        let conflicts = dependencies.shortcutConflicts.conflicts(for: purpose)
        if !conflicts.isEmpty {
            let others = conflicts.map(\.displayName).formatted(.list(type: .and))
            Label(String(localized: "This shortcut is also assigned to \(others)."), systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.yellow)
        }
    }
}

private struct AccessibilityWarning: View {
    let text: LocalizedStringKey

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
        .font(.callout)
    }
}

/// Shared per-source hold/toggle/hybrid picker — identical for every
/// source, just bound to a different `SettingsStore` property each time.
struct HotkeyModePicker: View {
    @Binding var mode: HotkeyMode

    var body: some View {
        Picker("Hotkey behavior", selection: $mode) {
            ForEach(HotkeyMode.allCases, id: \.self) { value in
                Text(value.displayName).tag(value)
            }
        }
        .pickerStyle(.segmented)
        Text(mode.explanation)
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

extension HotkeySource {
    var displayName: String {
        switch self {
        case .fnKey: String(localized: "Fn (Globe) key")
        case .keyboardShortcut: String(localized: "Custom shortcut")
        case .mouseButton: String(localized: "Spare mouse button")
        }
    }
}

extension ShortcutPurpose {
    var displayName: String {
        switch self {
        case .dictation: String(localized: "Dictation")
        case .commandMode: String(localized: "Command Mode")
        case .scratchpad: String(localized: "Scratchpad")
        case .undoCleanup: String(localized: "Undo cleanup")
        }
    }
}
