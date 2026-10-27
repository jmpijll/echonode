import FluidAudio
import SwiftUI

struct HistoryRow: View {
    @Environment(AppDependencies.self) private var dependencies
    let entry: DictationHistoryEntry

    /// Only worth a second line when it actually differs — most of the time
    /// cleanup/polish barely touches the transcript, so showing an identical
    /// raw line under every entry would just be noise.
    private var showsRawText: Bool {
        !entry.rawText.isEmpty && entry.rawText != entry.text
    }

    /// `nil` unless "Uncertain words" was on for this dictation. `confidenceData` decode failure is
    /// treated the same as absence, not an error — this is a diagnostic
    /// feature, never load-bearing for anything else in History.
    ///
    /// Nemotron's `TokenTiming.confidence` is a hardcoded `1.0` in
    /// FluidAudio's own vendored source, not a real computed signal — every token
    /// always scores above the highlight threshold, so running the
    /// highlighter against it doesn't "find nothing uncertain," it *can't*
    /// find anything, ever. Skipping it here is the honest behavior: no
    /// highlight shown, rather than one that silently means nothing.
    private var confidenceTimings: [TokenTiming]? {
        guard entry.engine != TranscriptionEngineKind.nemotronStreaming.rawValue,
              let data = entry.confidenceData
        else { return nil }
        return try? JSONDecoder().decode([TokenTiming].self, from: data)
    }

    /// The timings describe `rawText` (pre-cleanup/polish), not `text` — see
    /// `CapturedDictation.tokenTimings`'s doc comment. Highlight whichever
    /// line is actually shown *as* that raw text: the "Originally" line when
    /// it's shown separately, or the primary line itself when `rawText` and
    /// `text` are the same (nothing reworded it).
    @ViewBuilder
    private func text(_ content: String, highlightAsRaw: Bool) -> some View {
        if highlightAsRaw, let timings = confidenceTimings {
            Text(ConfidenceHighlighter.highlighted(content, tokenTimings: timings))
        } else {
            Text(content)
        }
    }

    /// App name, duration, and engine — all three were already
    /// recorded per entry but never shown anywhere.
    private var metadataLine: String {
        var parts: [String] = []
        if let bundleID = entry.targetAppBundleID {
            parts.append(InstalledApplicationDirectory.displayName(forBundleID: bundleID))
        }
        if entry.duration > 0 {
            parts.append("\(entry.duration.formatted(.number.precision(.fractionLength(1))))s")
        }
        // `persisted:` so a history entry saved with the retired
        // "appleSpeechStreaming" engine still renders as "Apple Speech"
        // rather than losing its badge.
        if let engine = TranscriptionEngineKind(persisted: entry.engine) {
            parts.append(engine.displayName)
        }
        return parts.joined(separator: " · ")
    }

    /// `showsRawText`'s two branches map to which line the confidence
    /// timings (computed on `rawText`) actually apply to — see
    /// `CapturedDictation.tokenTimings`'s doc comment.
    @ViewBuilder
    private var rawTextLine: some View {
        if let timings = confidenceTimings {
            let highlighted = Text(ConfidenceHighlighter.highlighted(entry.rawText, tokenTimings: timings))
            Text("Originally: \u{201C}\(highlighted)\u{201D}")
        } else {
            Text("Originally: \u{201C}\(entry.rawText)\u{201D}")
        }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                text(entry.text, highlightAsRaw: !showsRawText)
                    .lineLimit(3)
                if showsRawText {
                    rawTextLine
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if entry.cleanupUndone {
                    Label("Cleanup undone", systemImage: "arrow.uturn.backward")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 4) {
                    if !metadataLine.isEmpty {
                        Text(metadataLine)
                        Text("·")
                    }
                    Text(entry.timestamp, format: .dateTime)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let name = entry.audioFileName, dependencies.retranscription.runningRecording == name {
                ProgressView().controlSize(.small)
            }
            RecordingPlayButton(entry: entry)
            Button {
                copy(entry.text)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
            .accessibilityLabel("Copy")
        }
        .contextMenu {
            Button("Copy") { copy(entry.text) }
            if showsRawText {
                Button("Copy Original") { copy(entry.rawText) }
            }
            TranscribeAgainMenu(entry: entry)
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
