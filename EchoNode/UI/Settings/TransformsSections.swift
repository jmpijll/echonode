import SwiftData
import SwiftUI

/// Saved, named rewrite instructions ("Transforms") — run from the
/// menu bar's Transforms submenu against the current selection, without
/// speaking the instruction each time the way Command Mode's own hotkey
/// requires. An inline add row plus a plain list (Settings → Cleanup).
struct TransformsSections: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \TransformPreset.sortOrder) private var presets: [TransformPreset]

    @State private var newName = ""
    @State private var newInstruction = ""

    var body: some View {
        Section {
            TextField("Name (e.g. \u{201C}Summarize\u{201D})", text: $newName)
                .textFieldStyle(.roundedBorder)
            TextField("Instruction (e.g. \u{201C}Summarize this in one sentence\u{201D})", text: $newInstruction)
                .textFieldStyle(.roundedBorder)
            Button("Add Transform", action: addPreset)
                .disabled(trimmed(newName).isEmpty || trimmed(newInstruction).isEmpty)
        } header: {
            InfoLabel("Transforms", Self.note)
        }
        .settingsAnchor(.cleanup, "Transforms")

        Section("Saved Transforms") {
            if presets.isEmpty {
                Text("No transforms saved yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(presets) { preset in
                    TransformRow(preset: preset) {
                        dependencies.transforms.delete(preset)
                    }
                }
            }
        }
        .settingsAnchor(.cleanup, "Saved Transforms")
    }

    private static var note: Text {
        Text(
            """
            Save a rewrite instruction once, then apply it to any selected text from the menu bar's \
            More › Transforms menu — no need to speak it every time.
            """
        )
    }

    private func addPreset() {
        dependencies.transforms.add(name: trimmed(newName), instruction: trimmed(newInstruction))
        newName = ""
        newInstruction = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct TransformRow: View {
    let preset: TransformPreset
    let onDelete: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(preset.name).fontWeight(.medium)
                Text(preset.instruction)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove")
        }
    }
}
