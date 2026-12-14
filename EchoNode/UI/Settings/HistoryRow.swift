import SwiftUI

struct HistoryRow: View {
    @Environment(AppDependencies.self) private var dependencies
    let entry: DictationHistoryEntry
    @State private var loadedAppName: (bundleID: String, name: String)?

    /// Only worth a second line when it actually differs — most of the time
    /// cleanup/polish barely touches the transcript, so showing an identical
    /// raw line under every entry would just be noise.
    private var showsRawText: Bool {
        !entry.rawText.isEmpty && entry.rawText != entry.text
    }

    /// `nil` unless "Uncertain words" was on for this dictation. Undecodable
    /// timings are treated the same as absence, not an error — this is a
    /// diagnostic feature, never load-bearing for anything else in History.
    ///
    /// The decode and the matching behind it are kept per `(text, data)` in
    /// `ConfidenceHighlightCache`: `body` runs on every layout pass, and neither
    /// is work worth repeating for an unchanged row.
    private func highlight(_ content: String) -> AttributedString? {
        guard let data = entry.confidenceData else { return nil }
        return ConfidenceHighlightCache.shared.highlighted(content, confidenceData: data)
    }

    /// `highlight` is the already-resolved form of `content`, or `nil` to show
    /// it plain.
    @ViewBuilder
    private func text(_ content: String, highlight: AttributedString?) -> some View {
        if let highlight {
            Text(highlight)
        } else {
            Text(content)
        }
    }

    /// App name, duration, and engine — all three were already
    /// recorded per entry but never shown anywhere.
    private var metadataLine: String {
        var parts: [String] = []
        if let bundleID = entry.targetAppBundleID {
            let name = loadedAppName?.bundleID == bundleID
                ? loadedAppName?.name ?? bundleID
                : InstalledApplicationDirectory.cachedDisplayName(forBundleID: bundleID)
            parts.append(name)
        }
        if entry.duration > 0 {
            parts.append("\(entry.duration.formatted(.number.precision(.fractionLength(1))))s")
        }
        // `persisted:` so a history entry saved with the retired
        // "appleSpeechStreaming" engine still renders as "Apple Speech"
        // rather than losing its badge.
        if let engine = TranscriptionEngineKind(persisted: entry.engine) {
            parts.append(engine.displayName)
        } else if entry.engine == InsightsEntry.meetingEngine {
            parts.append(String(localized: "Meeting Notes"))
        }
        return parts.joined(separator: " · ")
    }

    /// `showsRawText`'s two branches map to which line the confidence
    /// timings (computed on `rawText`) actually apply to — see
    /// `CapturedDictation.tokenTimings`'s doc comment.
    @ViewBuilder
    private func rawTextLine(highlight: AttributedString?) -> some View {
        if let highlight {
            Text("Originally: \u{201C}\(Text(highlight))\u{201D}")
        } else {
            Text("Originally: \u{201C}\(entry.rawText)\u{201D}")
        }
    }

    var body: some View {
        // Resolved once per pass, for the one line this row highlights: the
        // timings describe `rawText` (pre-cleanup/polish), not `text`, so they
        // belong to the "Originally" line when it is shown separately and to
        // the primary line itself when nothing reworded the text.
        let rawHighlight = showsRawText ? highlight(entry.rawText) : nil
        let textHighlight = showsRawText ? nil : highlight(entry.text)
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                text(entry.text, highlight: textHighlight)
                    .lineLimit(3)
                if showsRawText {
                    rawTextLine(highlight: rawHighlight)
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
        .task(id: entry.targetAppBundleID) {
            guard let bundleID = entry.targetAppBundleID else {
                loadedAppName = nil
                return
            }
            _ = await InstalledApplicationDirectory.loadAll()
            guard !Task.isCancelled, entry.targetAppBundleID == bundleID else { return }
            loadedAppName = (bundleID, InstalledApplicationDirectory.cachedDisplayName(forBundleID: bundleID))
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
