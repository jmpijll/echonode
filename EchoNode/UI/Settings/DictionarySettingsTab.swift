import SwiftData
import SwiftUI

/// Personal dictionary corrections and voice snippets — both share the same
/// "say this, get that" shape and are read via `@Query` against the shared
/// `ModelContainer`.
struct DictionarySettingsTab: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictionaryEntry.phrase) private var entries: [DictionaryEntry]
    @Query(sort: \VoiceSnippet.trigger) private var snippets: [VoiceSnippet]

    @State private var newPhrase = ""
    @State private var newCorrection = ""
    @State private var newTrigger = ""
    @State private var newExpansion = ""

    var body: some View {
        Form {
            Section("Personal Dictionary") {
                Text("Fix words EchoNode consistently mishears — e.g. \u{201C}jimmy\u{201D} → \u{201C}Jamie\u{201D}.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Say", text: $newPhrase)
                        .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Insert instead", text: $newCorrection)
                        .textFieldStyle(.roundedBorder)
                    Button("Add", action: addDictionaryEntry)
                        .disabled(trimmed(newPhrase).isEmpty || trimmed(newCorrection).isEmpty)
                }
                ForEach(entries) { entry in
                    ReplacementRow(from: entry.phrase, to: entry.correction, isLearned: entry.isLearned) {
                        modelContext.delete(entry)
                        save()
                    }
                }
            }

            Section("Voice Snippets") {
                Text("Say a short cue to expand it into full text — e.g. \u{201C}my email\u{201D} → your address.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Say", text: $newTrigger)
                        .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Expands to", text: $newExpansion)
                        .textFieldStyle(.roundedBorder)
                    Button("Add", action: addSnippet)
                        .disabled(trimmed(newTrigger).isEmpty || trimmed(newExpansion).isEmpty)
                }
                ForEach(snippets) { snippet in
                    ReplacementRow(from: snippet.trigger, to: snippet.expansion) { modelContext.delete(snippet)
                        save()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addDictionaryEntry() {
        modelContext.insert(DictionaryEntry(phrase: trimmed(newPhrase), correction: trimmed(newCorrection)))
        save()
        newPhrase = ""
        newCorrection = ""
    }

    private func addSnippet() {
        modelContext.insert(VoiceSnippet(trigger: trimmed(newTrigger), expansion: trimmed(newExpansion)))
        save()
        newTrigger = ""
        newExpansion = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        try? modelContext.save()
    }
}

private struct ReplacementRow: View {
    let from: String
    let to: String
    var isLearned = false
    let onDelete: () -> Void

    var body: some View {
        HStack {
            Text(from)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(to).lineLimit(1)
            if isLearned {
                Label("Learned", systemImage: "wand.and.stars")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .help("Learned automatically from a Command Mode correction")
            }
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
    }
}
