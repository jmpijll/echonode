import SwiftData
import SwiftUI

/// Terms to boost during transcription — names, products, or jargon the ASR
/// backends commonly mishear. An inline add row plus a plain list (Settings →
/// Words).
struct VocabularySections: View {
    @Environment(AppDependencies.self) private var dependencies
    @Query(sort: \VocabularyTerm.sortOrder) private var terms: [VocabularyTerm]

    @State private var newText = ""
    @State private var newAliases = ""
    @State private var isConfirmingRemoval = false
    @State private var isConfirmingRemoveLearned = false

    private static let modelDisplayName = String(localized: "vocabulary-boosting")

    var body: some View {
        @Bindable var settings = dependencies.settings

        let boostNote = Text(
            """
            Corrects commonly-misheard names or jargon using the terms below. Parakeet and Nemotron need a \
            one-time ~97.5 MB download the first time you turn this on; Apple Speech uses it immediately, \
            no extra download. Whisper can't use vocabulary terms yet, so they have no effect while it is \
            your Speech Engine. Off by default — this adds a small amount of processing time to every \
            dictation.
            """
        )
        let learnNote = Text(
            """
            After each dictation, for about a minute and every few seconds, this feature re-reads the text of the \
            one field EchoNode just typed into, only while that app is in front and that field is selected. It \
            reads nothing else, never in password fields, and not in apps or sites where dictation is turned \
            off. If you replace a word EchoNode typed with a name or an uncommon term, that word is added \
            below, marked ✨. The text is only looked at in memory; the only thing this feature saves is the \
            word you added, and nothing leaves your Mac. Learned words help when vocabulary boosting is on.
            """
        )

        Section("Vocabulary") {
            Toggle(isOn: $settings.vocabularyBoostingEnabled) {
                InfoLabel("Enable vocabulary boosting", boostNote)
            }
            .settingsAnchor(.words, "Enable vocabulary boosting")
            .onChange(of: settings.vocabularyBoostingEnabled) { _, enabled in
                guard enabled else { return }
                Task { await dependencies.vocabularyBoosting.prepare() }
            }
            if settings.vocabularyBoostingEnabled {
                downloadStatusRow
            }
        }
        .settingsAnchor(.words, "Vocabulary")
        // Self-heal: if boosting is enabled but the CTC model isn't loaded
        // (fresh launch before the launch task finished, or a previously
        // failed download), visiting this pane retries — `prepare()` no-ops
        // when already loaded or already in flight.
        .task {
            if settings.vocabularyBoostingEnabled, !dependencies.vocabularyBoosting.isReady {
                await dependencies.vocabularyBoosting.prepare()
            }
        }

        Section {
            Toggle(isOn: $settings.learnWordsFromCorrections) {
                InfoLabel("Learn words from my corrections", learnNote)
            }
            .settingsAnchor(.words, "Learn words from my corrections")
            .settingsAnchor(.words, terms.contains(where: \.isLearned) ? "Learned words fallback" : "Remove all learned words")
            .onChange(of: settings.learnWordsFromCorrections) { _, enabled in
                if !enabled {
                    dependencies.dictation.correctionLearner.stop()
                }
            }
            Text(
                """
                After each dictation, rereads the field you dictated into for about a minute to pick up your \
                corrections. Only the word you add is saved, and nothing leaves your Mac.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            if terms.contains(where: \.isLearned) {
                Button("Remove all learned words", role: .destructive) { isConfirmingRemoveLearned = true }
                    .settingsAnchor(.words, "Remove all learned words")
                    .confirmationDialog("Remove all learned words?", isPresented: $isConfirmingRemoveLearned, titleVisibility: .visible) {
                        Button("Remove all learned words", role: .destructive) { dependencies.vocabulary.removeAllLearned() }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }

        Section {
            Text("Add a term for a name or word the transcript often gets wrong, with any common mishearings as aliases.")
                .font(.callout)
                .foregroundStyle(.secondary)
            TextField("Term (e.g. \u{201C}NVIDIA\u{201D})", text: $newText)
                .textFieldStyle(.roundedBorder)
            TextField("Aliases, comma-separated (optional, e.g. \u{201C}in video, envidia\u{201D})", text: $newAliases)
                .textFieldStyle(.roundedBorder)
            Button("Add Term", action: addTerm)
                .disabled(trimmed(newText).isEmpty)
        }

        Section("Saved Terms") {
            if terms.isEmpty {
                Text("No vocabulary terms saved yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(terms) { term in
                    VocabularyTermRow(term: term) {
                        dependencies.vocabulary.delete(term)
                    }
                }
            }
        }
        .settingsAnchor(.words, "Saved Terms")
    }

    private var downloadStatusRow: some View {
        HStack {
            switch dependencies.vocabularyBoosting.status {
            case .notDownloaded:
                Text("Not downloaded yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .downloading:
                ProgressView().controlSize(.small)
                Text("Downloading…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            Spacer()
            if case .ready = dependencies.vocabularyBoosting.status {
                Button("Remove Download", role: .destructive) {
                    isConfirmingRemoval = true
                }
                .confirmationDialog(
                    // Interpolated (not a fixed string) so this reuses the
                    // exact "Remove the downloaded %@ model?" catalog key
                    // `ModelsSettingsTab` already localizes, instead of
                    // adding a near-duplicate string.
                    "Remove the downloaded \(Self.modelDisplayName) model?",
                    isPresented: $isConfirmingRemoval,
                    titleVisibility: .visible
                ) {
                    Button("Remove Download", role: .destructive) {
                        dependencies.vocabularyBoosting.removeDownload()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    private func addTerm() {
        dependencies.vocabulary.add(text: trimmed(newText), aliasesText: trimmed(newAliases))
        newText = ""
        newAliases = ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct VocabularyTermRow: View {
    let term: VocabularyTerm
    let onDelete: () -> Void

    var body: some View {
        HStack {
            if term.isLearned {
                Image(systemName: "sparkles")
                    .foregroundStyle(.yellow)
                    .help("Learned from your corrections")
                    .accessibilityLabel("Learned from your corrections")
            }
            VStack(alignment: .leading) {
                Text(term.text).fontWeight(.medium)
                if !term.aliases.isEmpty {
                    Text(term.aliases.joined(separator: ", "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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
