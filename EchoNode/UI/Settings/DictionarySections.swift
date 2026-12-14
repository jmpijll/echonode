import SwiftData
import SwiftUI

/// Personal dictionary corrections and voice snippets — both share the same
/// "say this, get that" shape and are read via `@Query` against the shared
/// `ModelContainer`. Part of Settings → Words.
struct DictionarySections: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \DictionaryEntry.phrase) private var entries: [DictionaryEntry]
    @Query(sort: \VoiceSnippet.trigger) private var snippets: [VoiceSnippet]

    @State private var newPhrase = ""
    @State private var newCorrection = ""
    @State private var newTrigger = ""
    @State private var newExpansion = ""

    var body: some View {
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
                    dependencies.dictionary.delete(entry)
                }
            }
        }
        .settingsAnchor(.words, "Personal Dictionary")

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
                ReplacementRow(from: snippet.trigger, to: snippet.expansion) {
                    dependencies.snippets.delete(snippet)
                }
            }
        }
        .settingsAnchor(.words, "Voice Snippets")
    }

    private func addDictionaryEntry() {
        dependencies.dictionary.add(phrase: trimmed(newPhrase), correction: trimmed(newCorrection))
        newPhrase = ""
        newCorrection = ""
    }

    private func addSnippet() {
        dependencies.snippets.add(trigger: trimmed(newTrigger), expansion: trimmed(newExpansion))
        newTrigger = ""
        newExpansion = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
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
            .accessibilityLabel("Remove")
        }
    }
}
