import FoundationModels
import SwiftUI

/// Command Mode: the shortcut that isn't "start dictating", grouped with
/// Transforms.
struct CommandModeSections: View {
    private static var note: Text {
        Text(
            """
            Select text and speak an instruction to rewrite it — or speak with nothing selected to \
            generate text inline. Always hold-to-talk, and separate from the dictation shortcut.
            """
        )
    }

    var body: some View {
        Section {
            RecordedShortcutRow(title: "Command Mode shortcut", name: .commandMode, purpose: .commandMode)
                .settingsAnchor(.cleanup, "Command Mode shortcut")
            if case .unavailable = SystemLanguageModel.default.availability {
                Label(
                    "Command Mode needs Apple Intelligence, which is currently unavailable.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.yellow)
                .font(.callout)
            }
        } header: {
            InfoLabel("Command Mode", Self.note)
        }
        .settingsAnchor(.cleanup, "Command Mode")
    }
}

/// The scratchpad's show/hide shortcut.
struct ScratchpadSection: View {
    var body: some View {
        Section("Scratchpad") {
            RecordedShortcutRow(title: "Show/hide shortcut", name: .scratchpad, purpose: .scratchpad)
                .settingsAnchor(.cleanup, "Show/hide shortcut")
            Text("Opens a small floating notepad — dictate or use Command Mode in it just like any other text field.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .settingsAnchor(.cleanup, "Scratchpad")
    }
}
