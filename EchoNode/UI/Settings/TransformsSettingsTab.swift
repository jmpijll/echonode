import SwiftData
import SwiftUI

/// Saved, named rewrite instructions (M16, "Transforms") — run from the
/// menu bar's Transforms submenu against the current selection, without
/// speaking the instruction each time the way Command Mode's own hotkey
/// requires. Follows `DictionarySettingsTab`'s exact shape: an inline add
/// row plus a plain list, no drag reordering in this first pass.
struct TransformsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TransformPreset.sortOrder) private var presets: [TransformPreset]

    @State private var newName = ""
    @State private var newInstruction = ""

    var body: some View {
        Form {
            Section {
                Text(
                    """
                    Save a rewrite instruction once, then apply it to any selected text from the menu bar's \
                    Transforms submenu — no need to speak it every time.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                TextField("Name (e.g. \u{201C}Summarize\u{201D})", text: $newName)
                    .textFieldStyle(.roundedBorder)
                TextField("Instruction (e.g. \u{201C}Summarize this in one sentence\u{201D})", text: $newInstruction)
                    .textFieldStyle(.roundedBorder)
                Button("Add Transform", action: addPreset)
                    .disabled(trimmed(newName).isEmpty || trimmed(newInstruction).isEmpty)
            }

            Section("Saved Transforms") {
                if presets.isEmpty {
                    Text("No transforms saved yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(presets) { preset in
                        TransformRow(preset: preset) {
                            modelContext.delete(preset)
                            save()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addPreset() {
        dependencies.transforms.add(name: trimmed(newName), instruction: trimmed(newInstruction))
        newName = ""
        newInstruction = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        try? modelContext.save()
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
        }
    }
}
