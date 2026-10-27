import FoundationModels
import SwiftUI

/// Command Mode and the scratchpad: the two shortcuts that aren't "start
/// dictating", grouped with Transforms (Settings → Text).
struct CommandModeSections: View {
    var body: some View {
        Section("Command Mode") {
            RecordedShortcutRow(title: "Command Mode shortcut", name: .commandMode, purpose: .commandMode)
                .settingsAnchor(.text, "Command Mode shortcut")
            Text(
                """
                Select text and speak an instruction to rewrite it — or speak with nothing selected to \
                generate text inline. Always hold-to-talk, and separate from the dictation shortcut.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            if case .unavailable = SystemLanguageModel.default.availability {
                Label(
                    "Command Mode needs Apple Intelligence, which is currently unavailable.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.yellow)
                .font(.callout)
            }
        }
        .settingsAnchor(.text, "Command Mode")

        Section("Scratchpad") {
            RecordedShortcutRow(title: "Show/hide shortcut", name: .scratchpad, purpose: .scratchpad)
                .settingsAnchor(.text, "Show/hide shortcut")
            Text("Opens a small floating notepad — dictate or use Command Mode in it just like any other text field.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .settingsAnchor(.text, "Scratchpad")
    }
}
