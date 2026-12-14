import SwiftUI

/// The Library's "Keep recordings for 7 days" control with the space it uses.
/// Turning it off asks first, because it deletes every kept recording.
struct KeepRecordingsSection: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var usedBytes: Int64?
    @State private var isConfirmingTurnOff = false

    private var settings: SettingsStore {
        dependencies.settings
    }

    var body: some View {
        let history = dependencies.history
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Keep recordings for 7 days", isOn: Binding(get: { settings.keepRecordings }, set: setKeeps))
                .settingsAnchor(.library, "Keep recordings for 7 days")
            Text(
                """
                The audio of each dictation stays on this Mac for 7 days, so you can replay it or transcribe it again \
                with another Speech Engine. It never leaves your device.
                """
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            if let usedBytes, usedBytes > 0 {
                Text("Space used: \(ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: history.recordingsRevision) { usedBytes = await history.recordingsByteCount() }
        .confirmationDialog("Delete kept recordings?", isPresented: $isConfirmingTurnOff, titleVisibility: .visible) {
            Button("Delete Recordings", role: .destructive) { turnOffAndDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turning this off deletes every kept recording from this Mac. The text in your History stays.")
        }
    }

    private func setKeeps(_ isOn: Bool) {
        if isOn {
            settings.keepRecordings = true
        } else if usedBytes == 0 {
            // Nothing to confirm, but the cleanup still runs: the figure may be
            // stale, and a recording still being encoded has to be cancelled.
            turnOffAndDelete()
        } else {
            isConfirmingTurnOff = true
        }
    }

    /// The only way the setting goes off: never flipped on its own. It changes
    /// first, then `deleteAllRecordings` deletes the files and invalidates any
    /// encode still in flight so it can't land afterwards.
    private func turnOffAndDelete() {
        settings.keepRecordings = false
        dependencies.recordingPlayer.stop()
        Task { await dependencies.history.deleteAllRecordings() }
    }
}

/// Play/Stop for a history row's kept recording.
struct RecordingPlayButton: View {
    @Environment(AppDependencies.self) private var dependencies
    let entry: DictationHistoryEntry

    var body: some View {
        if let name = entry.audioFileName, let recordings = dependencies.history.recordings, let url = recordings.url(for: name) {
            let player = dependencies.recordingPlayer
            let isPlaying = player.playingName == name
            let label = isPlaying ? String(localized: "Stop playback") : String(localized: "Play recording")
            Button {
                player.toggle(name: name, url: url)
            } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
        }
    }
}

/// "Transcribe Again With ▸": one item per downloaded Speech Engine, disabled
/// while the app is busy (the same gate "Remove Download" uses).
struct TranscribeAgainMenu: View {
    @Environment(AppDependencies.self) private var dependencies
    let entry: DictationHistoryEntry

    var body: some View {
        let service = dependencies.retranscription
        let engines = TranscriptionEngineKind.allCases.filter { dependencies.modelManager.status[$0] == .ready }
        if entry.audioFileName != nil, !engines.isEmpty {
            Menu("Transcribe Again With") {
                ForEach(engines, id: \.self) { engine in
                    Button(engine.displayName) {
                        Task { await service.retranscribe(entry, using: engine) }
                    }
                    .disabled(!service.canStart(using: engine))
                }
            }
        }
    }
}

/// What another Speech Engine made of a recording. The user picks: copy it,
/// replace the entry's text with it, or close and keep everything as it was.
struct RetranscriptionResultSheet: View {
    @Environment(AppDependencies.self) private var dependencies
    let candidate: RetranscriptionService.Candidate

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transcribed with \(candidate.engine.displayName)")
                .font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Text("New text").font(.caption).foregroundStyle(.secondary)
                ScrollView { Text(candidate.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 140)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Current text").font(.caption).foregroundStyle(.secondary)
                ScrollView { Text(candidate.entry.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 100)
            }
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(candidate.text, forType: .string)
                }
                Spacer()
                Button("Close", role: .cancel) { dependencies.retranscription.candidate = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Replace Text") { dependencies.retranscription.replaceText(with: candidate) }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
